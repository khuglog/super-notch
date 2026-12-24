// Super Notch — Smart Eye Break (20-20-20) & Pomodoro Engine + Notch Views.

import AppKit
import CoreAudio
import CoreGraphics
import CoreMediaIO
import IOKit.pwr_mgt
import SwiftUI

// MARK: - UserDefaults helpers (file-private)

private func ebDefaultsInt(_ key: String, default fallback: Int, min lo: Int, max hi: Int) -> Int {
    let d = UserDefaults.standard
    guard d.object(forKey: key) != nil else { return fallback }
    return Swift.max(lo, Swift.min(hi, d.integer(forKey: key)))
}

private func ebDefaultsBool(_ key: String, default fallback: Bool) -> Bool {
    let d = UserDefaults.standard
    guard d.object(forKey: key) != nil else { return fallback }
    return d.bool(forKey: key)
}

// MARK: - 1. PomodoroEngine

@MainActor
final class PomodoroEngine: ObservableObject {
    static let shared = PomodoroEngine()

    enum Phase: String, CaseIterable, Sendable {
        case work
        case shortBreak
        case longBreak

        var title: String {
            switch self {
            case .work: return L("Tập trung", "Focus")
            case .shortBreak: return L("Nghỉ ngắn", "Short Break")
            case .longBreak: return L("Nghỉ dài", "Long Break")
            }
        }

        var symbol: String {
            switch self {
            case .work: return "flame.fill"
            case .shortBreak: return "leaf.fill"
            case .longBreak: return "cup.and.saucer.fill"
            }
        }

        var tint: Color {
            switch self {
            case .work: return NotchPalette.warning
            case .shortBreak, .longBreak: return NotchPalette.positive
            }
        }
    }

    private enum Keys {
        static let workMinutes = "pomoWorkMinutes"
        static let shortBreakMinutes = "pomoShortBreakMinutes"
        static let longBreakMinutes = "pomoLongBreakMinutes"
        static let sessionsBeforeLong = "pomoSessionsBeforeLong"
        static let autoStartNext = "pomoAutoStartNext"
        static let warnTwoMinutes = "pomoWarnTwoMinutes"
    }

    // MARK: Settings (UserDefaults-backed)

    @Published var workMinutes: Int {
        didSet {
            let clamped = max(1, min(180, workMinutes))
            if workMinutes != clamped {
                workMinutes = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.workMinutes)
            if phase == .work {
                if isRunning {
                    rescheduleTimers()
                } else {
                    accumulated = 0
                    twoMinWarnSent = false
                }
            }
        }
    }

    @Published var shortBreakMinutes: Int {
        didSet {
            let clamped = max(1, min(60, shortBreakMinutes))
            if shortBreakMinutes != clamped {
                shortBreakMinutes = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.shortBreakMinutes)
            if phase == .shortBreak {
                if isRunning {
                    rescheduleTimers()
                } else {
                    accumulated = 0
                    twoMinWarnSent = false
                }
            }
        }
    }

    @Published var longBreakMinutes: Int {
        didSet {
            let clamped = max(1, min(90, longBreakMinutes))
            if longBreakMinutes != clamped {
                longBreakMinutes = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.longBreakMinutes)
            if phase == .longBreak {
                if isRunning {
                    rescheduleTimers()
                } else {
                    accumulated = 0
                    twoMinWarnSent = false
                }
            }
        }
    }

    @Published var sessionsBeforeLongBreak: Int {
        didSet {
            let clamped = max(2, min(8, sessionsBeforeLongBreak))
            if sessionsBeforeLongBreak != clamped {
                sessionsBeforeLongBreak = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.sessionsBeforeLong)
        }
    }

    @Published var autoStartNext: Bool {
        didSet { UserDefaults.standard.set(autoStartNext, forKey: Keys.autoStartNext) }
    }

    @Published var warnTwoMinutesBefore: Bool {
        didSet {
            UserDefaults.standard.set(warnTwoMinutesBefore, forKey: Keys.warnTwoMinutes)
            if isRunning { rescheduleTimers() }
        }
    }

    // MARK: Runtime State

    @Published private(set) var phase: Phase = .work
    @Published private(set) var isRunning = false
    @Published private(set) var completedWorkSessions = 0
    @Published private(set) var linkedTaskTitle: String? = nil
    @Published private(set) var startedAt: Date? = nil
    @Published private(set) var accumulated: TimeInterval = 0

    // MARK: Coordinator Callbacks

    /// Called when a phase finishes naturally: `(finishedPhase, nextPhase)`.
    var onPhaseCompleted: ((Phase, Phase) -> Void)?
    /// Called once when `warnTwoMinutesBefore` is enabled and 2 minutes remain.
    var onTwoMinuteWarning: ((Phase) -> Void)?

    // MARK: Internals (event-driven one-shot timers only)

    private var doneTimer: Timer?
    private var twoMinWarnTimer: Timer?
    private var twoMinWarnSent = false
    private var wakeObserver: NSObjectProtocol?

    private init() {
        self.workMinutes = ebDefaultsInt(Keys.workMinutes, default: 25, min: 1, max: 180)
        self.shortBreakMinutes = ebDefaultsInt(Keys.shortBreakMinutes, default: 5, min: 1, max: 60)
        self.longBreakMinutes = ebDefaultsInt(Keys.longBreakMinutes, default: 15, min: 1, max: 90)
        self.sessionsBeforeLongBreak = ebDefaultsInt(Keys.sessionsBeforeLong, default: 4, min: 2, max: 8)
        self.autoStartNext = ebDefaultsBool(Keys.autoStartNext, default: false)
        self.warnTwoMinutesBefore = ebDefaultsBool(Keys.warnTwoMinutes, default: true)
    }

    // MARK: Computed Helpers

    var phaseDuration: TimeInterval {
        switch phase {
        case .work: return TimeInterval(max(1, workMinutes) * 60)
        case .shortBreak: return TimeInterval(max(1, shortBreakMinutes) * 60)
        case .longBreak: return TimeInterval(max(1, longBreakMinutes) * 60)
        }
    }

    var isActive: Bool { isRunning || accumulated > 0 }
    var isCompactVisible: Bool { isRunning }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    func remaining(at now: Date) -> TimeInterval {
        max(0, phaseDuration - elapsed(at: now))
    }

    func progress(at now: Date) -> Double {
        let total = phaseDuration
        guard total > 0 else { return 0 }
        return min(1, max(0, elapsed(at: now) / total))
    }

    // MARK: Controls

    func start(taskTitle: String? = nil) {
        // Khối Tập trung tắt: không lối vào nào (lịch, menu, phím) được chạy Pomodoro.
        guard FeatureCenter.shared.isEnabled(.timer) else { return }
        if let raw = taskTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            linkedTaskTitle = raw
        }
        phase = .work
        accumulated = 0
        startedAt = Date()
        isRunning = true
        twoMinWarnSent = false
        ensureWakeObserver()
        rescheduleTimers()
    }

    func setLinkedTask(_ title: String?) {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        linkedTaskTitle = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    func clearLinkedTask() {
        linkedTaskTitle = nil
    }

    func toggle() {
        if isRunning {
            pause()
        } else {
            guard FeatureCenter.shared.isEnabled(.timer) else { return }
            let now = Date()
            if remaining(at: now) <= 0.1 {
                accumulated = 0
                twoMinWarnSent = false
            }
            startedAt = now
            isRunning = true
            ensureWakeObserver()
            rescheduleTimers()
        }
    }

    func pause() {
        guard isRunning else { return }
        accumulated = min(phaseDuration, elapsed(at: Date()))
        startedAt = nil
        isRunning = false
        invalidateTimers()
    }

    func reset() {
        invalidateTimers()
        if isRunning || accumulated > 0 {
            isRunning = false
            startedAt = nil
            accumulated = 0
            twoMinWarnSent = false
        } else if phase != .work {
            phase = .work
            twoMinWarnSent = false
        }
    }

    func skipPhase() {
        invalidateTimers()
        let next: Phase = (phase == .work) ? .shortBreak : .work
        phase = next
        accumulated = 0
        startedAt = nil
        isRunning = false
        twoMinWarnSent = false
    }

    /// Dừng hẳn và về pha làm việc ban đầu, để bật lại khối Tập trung là bắt đầu sạch.
    func stop() {
        invalidateTimers()
        removeWakeObserver()
        isRunning = false
        startedAt = nil
        accumulated = 0
        phase = .work
        twoMinWarnSent = false
    }

    // MARK: Event-Driven Scheduling

    private func ensureWakeObserver() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRunning else { return }
                self.checkDone()
            }
        }
    }

    private func removeWakeObserver() {
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
    }

    private func invalidateTimers() {
        doneTimer?.invalidate()
        doneTimer = nil
        twoMinWarnTimer?.invalidate()
        twoMinWarnTimer = nil
    }

    private func rescheduleTimers() {
        invalidateTimers()
        guard isRunning else { return }

        let now = Date()
        let rem = remaining(at: now)
        if rem <= 0.05 {
            handlePhaseCompletion()
            return
        }

        let done = Timer(timeInterval: rem + 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDone() }
        }
        done.tolerance = 0.1
        RunLoop.main.add(done, forMode: .common)
        doneTimer = done

        if warnTwoMinutesBefore && !twoMinWarnSent && rem > 125 {
            let delay = rem - 120
            let warn = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.fireTwoMinuteWarning() }
            }
            warn.tolerance = 0.5
            RunLoop.main.add(warn, forMode: .common)
            twoMinWarnTimer = warn
        }
    }

    private func checkDone() {
        guard isRunning else { return }
        if remaining(at: Date()) > 0.25 {
            rescheduleTimers()
            return
        }
        handlePhaseCompletion()
    }

    private func fireTwoMinuteWarning() {
        guard isRunning, warnTwoMinutesBefore, !twoMinWarnSent else { return }
        twoMinWarnSent = true
        onTwoMinuteWarning?(phase)
    }

    private func handlePhaseCompletion() {
        invalidateTimers()
        let finished = phase
        let next: Phase
        if finished == .work {
            completedWorkSessions += 1
            let cycle = max(2, sessionsBeforeLongBreak)
            next = (completedWorkSessions % cycle == 0) ? .longBreak : .shortBreak
        } else {
            next = .work
        }

        phase = next
        accumulated = 0
        startedAt = nil
        twoMinWarnSent = false

        NSSound(named: NSSound.Name("Glass"))?.play()

        if autoStartNext {
            startedAt = Date()
            isRunning = true
            rescheduleTimers()
        } else {
            isRunning = false
        }

        onPhaseCompleted?(finished, next)
    }
}

// MARK: - 2. EyeBreakEngine

@MainActor
final class EyeBreakEngine: ObservableObject {
    static let shared = EyeBreakEngine()

    private enum Keys {
        static let enabled = "eyeBreakEnabled"
        static let workIntervalMinutes = "eyeBreakIntervalMin"
        static let breakDurationSeconds = "eyeBreakDurationSec"
        static let pauseDuringCalls = "eyeBreakPauseCalls"
        static let pauseDuringFullscreen = "eyeBreakPauseFullscreen"
        static let pauseWhileTyping = "eyeBreakPauseTyping"
        static let showDimOverlay = "eyeBreakDimOverlay"
        static let completedCount = "eyeBreakCompletedCount"
        static let completedDay = "eyeBreakCompletedDay"
    }

    // MARK: Settings (UserDefaults-backed)

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Keys.enabled)
            if enabled {
                lastTickAt = Date()
                // Chưa `setup()` hoặc đã `stop()` (khối Tập trung tắt): chỉ lưu tuỳ chọn, không chạy nhịp đếm.
                if isSetUp { startTickTimer() }
            } else {
                stopTickTimer()
                if isBreakActive {
                    finishBreak(completed: false)
                }
                let wasPending = pendingPrompt
                pendingPrompt = false
                deferredReason = nil
                typingDeferralSeconds = 0
                lastTickAt = nil
                if wasPending { onBreakDismissed?() }
            }
        }
    }

    @Published var workIntervalMinutes: Int {
        didSet {
            let clamped = max(5, min(120, workIntervalMinutes))
            if workIntervalMinutes != clamped {
                workIntervalMinutes = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.workIntervalMinutes)
            let maxSec = TimeInterval(clamped * 60)
            if activeWorkSeconds > maxSec {
                activeWorkSeconds = maxSec
            }
        }
    }

    @Published var breakDurationSeconds: Int {
        didSet {
            let clamped = max(5, min(120, breakDurationSeconds))
            if breakDurationSeconds != clamped {
                breakDurationSeconds = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.breakDurationSeconds)
        }
    }

    @Published var pauseDuringCalls: Bool {
        didSet { UserDefaults.standard.set(pauseDuringCalls, forKey: Keys.pauseDuringCalls) }
    }

    @Published var pauseDuringFullscreen: Bool {
        didSet { UserDefaults.standard.set(pauseDuringFullscreen, forKey: Keys.pauseDuringFullscreen) }
    }

    @Published var pauseWhileTyping: Bool {
        didSet { UserDefaults.standard.set(pauseWhileTyping, forKey: Keys.pauseWhileTyping) }
    }

    @Published var showDimOverlay: Bool {
        didSet {
            UserDefaults.standard.set(showDimOverlay, forKey: Keys.showDimOverlay)
            if isBreakActive {
                if showDimOverlay {
                    showOverlays()
                } else {
                    closeOverlays()
                }
            }
        }
    }

    // MARK: Runtime State

    /// Không gắn `@Published` để tránh đánh thức `IslandView`/`CompactView`/`NotchController` mỗi 2 giây;
    /// `EyeBreakNotchView` đọc qua `TimelineView` khi tab đang mở.
    private(set) var activeWorkSeconds: TimeInterval = 0
    @Published private(set) var isBreakActive = false
    @Published private(set) var breakRemainingSeconds: Int = 0
    @Published private(set) var breaksCompletedToday: Int = 0
    @Published private(set) var deferredReason: String? = nil
    @Published private(set) var pendingPrompt = false {
        didSet {
            if !pendingPrompt {
                pendingPromptSince = nil
            } else if !oldValue {
                pendingPromptSince = Date()
            }
        }
    }

    // MARK: Coordinator Callbacks

    var onBreakDue: (() -> Void)?
    var onBreakFinished: (() -> Void)?
    var onBreakDismissed: (() -> Void)?

    // MARK: Background HAL Probe Cache (tránh IPC đồng bộ trên MainActor)

    private struct EnvProbeResult: Sendable {
        var micActive: Bool = false
        var camActive: Bool = false
        var externalDisplayAssertion: Bool = false
    }
    private let probeQueue = DispatchQueue(label: "com.hungnguyen719.supernotch.eyebreak-probe", qos: .utility)
    private var probeInFlight = false
    private var cachedProbe = EnvProbeResult()

    // MARK: Quy tắc nghỉ tự nhiên & nhắc lại (hàm thuần để kiểm thử)

    /// Đọc/xem mà không chạm chuột phím vẫn là đang nhìn màn hình: chỉ coi là đã nghỉ khi vắng máy từ 5 phút.
    nonisolated static let naturalRestIdleSeconds: TimeInterval = 5 * 60
    /// Lời nhắc không ai trả lời thì nhắc lại sau 5 phút.
    nonisolated static let rePromptIntervalSeconds: TimeInterval = 5 * 60

    nonisolated static func shouldResetForIdle(idleSeconds: TimeInterval) -> Bool {
        idleSeconds >= naturalRestIdleSeconds
    }

    nonisolated static func shouldRePrompt(pendingSince: Date?, now: Date) -> Bool {
        guard let pendingSince else { return false }
        return now.timeIntervalSince(pendingSince) >= rePromptIntervalSeconds
    }

    // MARK: Computed Helpers

    var secondsUntilNextBreak: TimeInterval {
        max(0, TimeInterval(max(5, workIntervalMinutes) * 60) - activeWorkSeconds)
    }

    // MARK: Internals

    private var isSetUp = false
    private var tickTimer: Timer?
    private var breakTimer: Timer?
    private var lastTickAt: Date?
    /// Lúc lời nhắc nghỉ hiện tại được đưa ra (hoặc nhắc lại lần gần nhất); nil khi không có lời nhắc nào đang chờ.
    private var pendingPromptSince: Date?
    private var typingDeferralSeconds: TimeInterval = 0
    private var isScreenLockedFlag = false
    private var isSystemAsleepFlag = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var overlayPanels: [EyeBreakOverlayPanel] = []
    private var recordedDayKey: String = ""

    private init() {
        self.enabled = ebDefaultsBool(Keys.enabled, default: false)
        self.workIntervalMinutes = ebDefaultsInt(Keys.workIntervalMinutes, default: 20, min: 5, max: 120)
        self.breakDurationSeconds = ebDefaultsInt(Keys.breakDurationSeconds, default: 20, min: 5, max: 120)
        self.pauseDuringCalls = ebDefaultsBool(Keys.pauseDuringCalls, default: true)
        self.pauseDuringFullscreen = ebDefaultsBool(Keys.pauseDuringFullscreen, default: true)
        self.pauseWhileTyping = ebDefaultsBool(Keys.pauseWhileTyping, default: true)
        self.showDimOverlay = ebDefaultsBool(Keys.showDimOverlay, default: false)

        let today = Self.dayKey(for: Date())
        let storedDay = UserDefaults.standard.string(forKey: Keys.completedDay) ?? ""
        if storedDay == today {
            self.breaksCompletedToday = max(0, UserDefaults.standard.integer(forKey: Keys.completedCount))
        } else {
            self.breaksCompletedToday = 0
            UserDefaults.standard.set(0, forKey: Keys.completedCount)
            UserDefaults.standard.set(today, forKey: Keys.completedDay)
        }
        self.recordedDayKey = today
    }

    // MARK: Lifecycle

    /// Đang gắn observer ngủ / khoá màn hình (đã `setup()`, chưa `stop()`). Khối Tập trung tắt thì false.
    var isObserving: Bool { !workspaceObservers.isEmpty || !distributedObservers.isEmpty }

    /// Khối Tập trung đang tắt thì không gắn observer, không chạy nhịp đếm. Gọi lại khi đã chạy chỉ làm mới nhịp đếm.
    func setup() {
        guard FeatureCenter.shared.isEnabled(.timer) else { return }
        refreshDayRollover()
        guard !isSetUp else {
            if enabled { startTickTimer() }
            return
        }
        isSetUp = true

        let ws = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleSystemRestStart(asleep: true) }
            }
        )
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleSystemRestStart(asleep: true) }
            }
        )
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleSystemRestEnd(asleep: false) }
            }
        )
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleSystemRestEnd(asleep: false) }
            }
        )

        let dnc = DistributedNotificationCenter.default()
        distributedObservers.append(
            dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleScreenLockChanged(locked: true) }
            }
        )
        distributedObservers.append(
            dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleScreenLockChanged(locked: false) }
            }
        )

        if enabled {
            lastTickAt = Date()
            startTickTimer()
        }
    }

    /// Gỡ hết: nhịp đếm, lượt nghỉ, lớp phủ và mọi observer (cả các observer `setup()` luôn gắn).
    func stop() {
        let hadPrompt = pendingPrompt || isBreakActive
        stopTickTimer()
        stopBreakTimer()
        closeOverlays()

        let ws = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { ws.removeObserver(obs) }
        workspaceObservers.removeAll()

        let dnc = DistributedNotificationCenter.default()
        for obs in distributedObservers { dnc.removeObserver(obs) }
        distributedObservers.removeAll()

        isBreakActive = false
        breakRemainingSeconds = 0
        pendingPrompt = false
        deferredReason = nil
        typingDeferralSeconds = 0
        lastTickAt = nil
        isSetUp = false
        // Đang nhắc nghỉ mắt thì gỡ luôn thông báo trên tai thỏ.
        if hadPrompt { onBreakDismissed?() }
    }

    // MARK: Actions

    func startBreakNow() {
        // Khối Tập trung tắt: không lối vào nào (thông báo, menu, phím) được mở lượt nghỉ mắt.
        guard FeatureCenter.shared.isEnabled(.timer) else { return }
        stopBreakTimer()
        closeOverlays()

        pendingPrompt = false
        deferredReason = nil
        typingDeferralSeconds = 0
        activeWorkSeconds = 0
        isBreakActive = true
        breakRemainingSeconds = max(5, breakDurationSeconds)

        if showDimOverlay {
            showOverlays()
        }

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.breakTick() }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        breakTimer = timer
    }

    func snooze(minutes: Int) {
        let mins = max(1, minutes)
        let threshold = TimeInterval(max(5, workIntervalMinutes) * 60)
        if isBreakActive {
            finishBreak(completed: false)
        }
        activeWorkSeconds = max(0, threshold - TimeInterval(mins * 60))
        pendingPrompt = false
        deferredReason = nil
        typingDeferralSeconds = 0
        lastTickAt = Date()
        onBreakDismissed?()
    }

    func skipBreak() {
        let wasActive = isBreakActive
        if isBreakActive {
            finishBreak(completed: false)
        }
        activeWorkSeconds = 0
        pendingPrompt = false
        deferredReason = nil
        typingDeferralSeconds = 0
        lastTickAt = Date()
        if !wasActive { onBreakDismissed?() }
    }

    // MARK: Internal Tick & Break Progression

    private func startTickTimer() {
        guard tickTimer == nil else { return }
        lastTickAt = Date()
        // 5 giây là đủ: dt đã chặn 6 giây nên vẫn đếm đúng, mà ít lần dò phần cứng hơn.
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 1.0
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func stopBreakTimer() {
        breakTimer?.invalidate()
        breakTimer = nil
    }

    /// Hết ngủ / mở khoá thì chạy lại nhịp đếm (nếu đang bật và đã setup).
    private func resumeTickAfterRest() {
        if enabled && isSetUp { startTickTimer() }
    }

    private func handleSystemRestStart(asleep: Bool) {
        isSystemAsleepFlag = asleep
        // Máy ngủ / màn hình tắt: dừng nhịp đếm cho khỏi thức dậy vô ích.
        stopTickTimer()
        if isBreakActive {
            finishBreak(completed: false)
        }
        resetNaturalRest()
    }

    private func handleSystemRestEnd(asleep: Bool) {
        isSystemAsleepFlag = asleep
        lastTickAt = Date()
        refreshDayRollover()
        resumeTickAfterRest()
    }

    private func handleScreenLockChanged(locked: Bool) {
        isScreenLockedFlag = locked
        if locked {
            stopTickTimer()
            if isBreakActive {
                finishBreak(completed: false)
            }
            resetNaturalRest()
        } else {
            lastTickAt = Date()
            refreshDayRollover()
            resumeTickAfterRest()
        }
    }

    private func resetNaturalRest() {
        let wasPending = pendingPrompt
        if activeWorkSeconds != 0 { activeWorkSeconds = 0 }
        if pendingPrompt { pendingPrompt = false }
        if deferredReason != nil { deferredReason = nil }
        typingDeferralSeconds = 0
        if wasPending { onBreakDismissed?() }
    }

    private func refreshEnvProbeAsync() {
        guard !probeInFlight else { return }
        let checkCalls = pauseDuringCalls
        let checkDisplay = pauseDuringFullscreen
        guard checkCalls || checkDisplay else {
            cachedProbe = EnvProbeResult()
            return
        }
        probeInFlight = true
        probeQueue.async { [weak self] in
            let mic = checkCalls ? Self.isMicActive() : false
            let cam = checkCalls ? Self.isCameraActive() : false
            let disp = checkDisplay ? Self.hasExternalDisplaySleepAssertion() : false
            let res = EnvProbeResult(micActive: mic, camActive: cam, externalDisplayAssertion: disp)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.cachedProbe = res
                self.probeInFlight = false
            }
        }
    }

    private func tick() {
        guard enabled else {
            stopTickTimer()
            return
        }
        refreshDayRollover()

        let now = Date()
        let dt = min(max(lastTickAt.map { now.timeIntervalSince($0) } ?? 2.0, 0), 6.0)
        lastTickAt = now

        if isBreakActive { return }

        // User locked screen, display slept, or stayed away from the Mac for >= 5 minutes.
        if isSystemAsleepFlag || isScreenLockedFlag || Self.isScreenLockedNow() {
            resetNaturalRest()
            return
        }

        let idle = Self.systemIdleSeconds()
        if Self.shouldResetForIdle(idleSeconds: idle) {
            resetNaturalRest()
            return
        }

        // Làm mới cảm biến HAL/IOKit bất đồng bộ trên hàng đợi nền (không chặn MainActor).
        refreshEnvProbeAsync()

        // Smart deferral: calls, screen recording, fullscreen app, presentation mode, or video display-sleep assertion.
        if let reason = evaluateEnvironmentDeferral() {
            if deferredReason != reason { deferredReason = reason }
            if pendingPrompt {
                pendingPrompt = false
                onBreakDismissed?()
            }
            return
        }

        if pendingPrompt {
            if deferredReason != nil { deferredReason = nil }
            // Lời nhắc bị bỏ lơ (banner bị thông báo khác thế chỗ, hoặc đang tắt thông báo): nhắc lại thay vì kẹt mãi.
            if Self.shouldRePrompt(pendingSince: pendingPromptSince, now: now) {
                pendingPromptSince = now
                onBreakDue?()
            }
            return
        }

        let threshold = TimeInterval(max(5, workIntervalMinutes) * 60)
        activeWorkSeconds = min(threshold, activeWorkSeconds + dt)

        if activeWorkSeconds >= threshold {
            if pauseWhileTyping && Self.isActivelyTypingOrDragging() && typingDeferralSeconds < 60 {
                typingDeferralSeconds += dt
                let typingHint = L("Đang gõ — sẽ nhắc sau vài giây", "Typing — will remind shortly")
                if deferredReason != typingHint { deferredReason = typingHint }
                return
            }
            typingDeferralSeconds = 0
            if deferredReason != nil { deferredReason = nil }
            pendingPrompt = true
            onBreakDue?()
        } else if deferredReason != nil {
            deferredReason = nil
        }
    }

    private func breakTick() {
        guard isBreakActive else {
            stopBreakTimer()
            return
        }
        if breakRemainingSeconds > 1 {
            breakRemainingSeconds -= 1
        } else {
            finishBreak(completed: true)
        }
    }

    private func finishBreak(completed: Bool) {
        stopBreakTimer()
        closeOverlays()

        isBreakActive = false
        breakRemainingSeconds = 0
        activeWorkSeconds = 0
        pendingPrompt = false
        deferredReason = nil
        typingDeferralSeconds = 0
        lastTickAt = Date()

        if completed {
            refreshDayRollover()
            breaksCompletedToday += 1
            UserDefaults.standard.set(breaksCompletedToday, forKey: Keys.completedCount)
            UserDefaults.standard.set(recordedDayKey, forKey: Keys.completedDay)
            NSSound(named: NSSound.Name("Glass"))?.play()
            onBreakFinished?()
        } else {
            onBreakDismissed?()
        }
    }

    private func refreshDayRollover() {
        let today = Self.dayKey(for: Date())
        guard today != recordedDayKey else { return }
        recordedDayKey = today
        breaksCompletedToday = 0
        UserDefaults.standard.set(0, forKey: Keys.completedCount)
        UserDefaults.standard.set(today, forKey: Keys.completedDay)
    }

    private static func dayKey(for date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    // MARK: Smart Context Detection (macOS 14+ zero-permission APIs)

    private func evaluateEnvironmentDeferral() -> String? {
        if PresentationModeController.shared.isActive {
            return L("Tạm hoãn: Chế độ Thuyết trình", "Paused: Presentation mode")
        }
        if pauseDuringCalls {
            if cachedProbe.micActive || cachedProbe.camActive {
                return L("Tạm hoãn: Đang gọi / họp", "Paused: In a call")
            }
        }
        if pauseDuringFullscreen {
            if ScreenRecorderEngine.shared.isActive {
                return L("Tạm hoãn: Đang quay màn hình", "Paused: Screen recording")
            }
            if AppDelegate.shared?.model.isFrontAppFullscreen == true {
                return L("Tạm hoãn: Toàn màn hình", "Paused: Fullscreen app")
            }
            if cachedProbe.externalDisplayAssertion {
                return L("Tạm hoãn: Đang phát video / trình chiếu", "Paused: Video / Presentation")
            }
        }
        return nil
    }

    private static func systemIdleSeconds() -> TimeInterval {
        guard let anyInput = CGEventType(rawValue: ~UInt32(0)) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
    }

    private static func isActivelyTypingOrDragging() -> Bool {
        let keyIdle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        let dragIdle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDragged)
        return keyIdle < 3.0 || dragIdle < 2.0
    }

    private static func isScreenLockedNow() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private nonisolated static func isMicActive() -> Bool {
        CA.inputDevices().contains { CA.isRunningSomewhere($0) }
    }

    /// Queries CoreMediaIO HAL state directly — zero camera TCC permission prompt.
    private nonisolated static func isCameraActive() -> Bool {
        var devicesAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        let sys = CMIOObjectID(kCMIOObjectSystemObject)
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(sys, &devicesAddr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }
        let capacity = Int(dataSize) / MemoryLayout<CMIOObjectID>.size
        guard capacity > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: capacity)
        var dataUsed: UInt32 = 0
        guard CMIOObjectGetPropertyData(sys, &devicesAddr, 0, nil, dataSize, &dataUsed, &devices) == noErr else {
            return false
        }
        let count = min(capacity, Int(dataUsed) / MemoryLayout<CMIOObjectID>.size)
        var runAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        for i in 0..<count {
            let dev = devices[i]
            guard CMIOObjectHasProperty(dev, &runAddr) else { continue }
            var running: UInt32 = 0
            var used: UInt32 = 0
            let status = CMIOObjectGetPropertyData(
                dev,
                &runAddr,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &used,
                &running
            )
            if status == noErr && running != 0 {
                return true
            }
        }
        return false
    }

    /// Detects video playback / presentation display-sleep assertions from processes other than Super Notch.
    private nonisolated static func hasExternalDisplaySleepAssertion() -> Bool {
        var unmanagedDict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanagedDict) == kIOReturnSuccess,
              let rawDict = unmanagedDict?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return false
        }
        let myPid = Int(getpid())
        for (pidNum, assertions) in rawDict {
            if pidNum.intValue == myPid { continue }
            for assertion in assertions {
                guard let assertType = assertion["AssertType"] as? String else { continue }
                let level = (assertion["AssertLevel"] as? Int) ?? 1
                guard level != 0 else { continue }
                if assertType == "PreventUserIdleDisplaySleep" || assertType == "NoDisplaySleepAssertion" {
                    return true
                }
            }
        }
        return false
    }

    // MARK: Multi-Screen Dim Overlay Panels

    private func showOverlays() {
        closeOverlays()
        for screen in NSScreen.screens {
            let panel = EyeBreakOverlayPanel(screen: screen, engine: self)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                panel.animator().alphaValue = 1
            }
            overlayPanels.append(panel)
        }
        AppDelegate.shared?.controller.bringToFront()
    }

    private func closeOverlays() {
        for panel in overlayPanels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        overlayPanels.removeAll()
    }
}

// MARK: - EyeBreakOverlayPanel

@MainActor
final class EyeBreakOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, engine: EyeBreakEngine) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = false
        // Right below Notch window (mainMenu + 3) so the Notch remains on top.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        sharingType = .none
        contentView = NSHostingView(rootView: EyeBreakOverlayContentView(engine: engine))
    }
}

private struct EyeBreakOverlayContentView: View {
    @ObservedObject var engine: EyeBreakEngine

    var body: some View {
        let total = max(1, engine.breakDurationSeconds)
        let progress = min(1, max(0, Double(total - engine.breakRemainingSeconds) / Double(total)))

        ZStack {
            Color.black.opacity(0.68)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.12), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            NotchPalette.positive,
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(HoverAnim.layout, value: progress)

                    VStack(spacing: 4) {
                        Image(systemName: "eye.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(NotchPalette.positive)
                        NumericReadout(
                            text: "\(engine.breakRemainingSeconds)s",
                            template: "88s",
                            alignment: .center
                        )
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(NotchPalette.textPrimary)
                    }
                }
                .frame(width: 108, height: 108)

                VStack(spacing: 5) {
                    Text(L("Thư giãn mắt · Quy tắc 20-20-20", "Rest your eyes · 20-20-20 Rule"))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(NotchPalette.textPrimary)
                    Text(L("Hãy nhìn xa khoảng 6 mét trong vài giây để giảm mỏi mắt.", "Look about 20 feet away to let your eyes relax."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(NotchPalette.textSecondary)
                }

                Button {
                    engine.skipBreak()
                } label: {
                    Text(L("Bỏ qua", "Skip"))
                }
                .buttonStyle(NotchButtonStyle(.secondary))
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 26)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.black.opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
        }
    }
}

// MARK: - 3. Notch Sub-Tab Views

struct PomodoroNotchView: View {
    @ObservedObject var engine: PomodoroEngine
    private let workPresets = [15, 25, 45, 50]

    @MainActor
    init(engine: PomodoroEngine) {
        self.engine = engine
    }

    @MainActor
    init() {
        self.engine = .shared
    }

    var body: some View {
        let phaseTint = engine.phase.tint
        HStack(spacing: 12) {
            leftCard(phaseTint: phaseTint)
            rightCard(phaseTint: phaseTint)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: 148, alignment: .top)
    }

    private func leftCard(phaseTint: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            // Phase badge + optional linked task pill
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: engine.phase.symbol)
                        .font(.system(size: 10, weight: .semibold))
                    Text(engine.phase.title)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(phaseTint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(phaseTint.opacity(0.18)))

                if let task = engine.linkedTaskTitle, !task.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "checklist")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(NotchPalette.textSecondary)
                        Text(task)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(NotchPalette.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        NotchMiniIconButton(
                            symbol: "xmark",
                            size: 17,
                            iconSize: 8,
                            foreground: NotchPalette.textSecondary,
                            fillOpacity: 0.10,
                            help: L("Bỏ gắn công việc", "Unlink task")
                        ) {
                            engine.clearLinkedTask()
                        }
                    }
                    .padding(.leading, 7)
                    .padding(.trailing, 3)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }

                Spacer(minLength: 0)
            }

            // Live countdown + thin progress bar
            TimelineView(.periodic(from: .now, by: engine.isRunning ? 0.25 : 3600.0)) { ctx in
                let rem = engine.remaining(at: ctx.date)
                let prog = engine.progress(at: ctx.date)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        NumericReadout(
                            text: formatClock(rem),
                            template: "88:88",
                            alignment: .leading
                        )
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .foregroundStyle(engine.isRunning ? phaseTint : NotchPalette.textPrimary)

                        NumericReadout(
                            text: "\(Int((prog * 100).rounded()))%",
                            template: NumericReadout.percentTemplate,
                            alignment: .leading
                        )
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchPalette.textMuted)

                        Spacer(minLength: 0)
                    }

                    GeometryReader { geo in
                        let fillW = max(0, min(geo.size.width, geo.size.width * prog))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(phaseTint)
                                .frame(width: fillW)
                        }
                    }
                    .frame(height: 4)
                }
            }

            // Action bar
            HStack(spacing: 6) {
                Button {
                    engine.toggle()
                } label: {
                    Text(
                        engine.isRunning
                            ? L("Tạm dừng", "Pause")
                            : (engine.accumulated > 0 ? L("Tiếp tục", "Resume") : L("Bắt đầu", "Start"))
                    )
                }
                .buttonStyle(NotchButtonStyle(.primary, size: .compact))

                Button {
                    engine.skipPhase()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(L("Bỏ qua", "Skip"))
                    }
                }
                .buttonStyle(NotchButtonStyle(.secondary, size: .compact))

                Button {
                    engine.reset()
                } label: {
                    Text(L("Đặt lại", "Reset"))
                }
                .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                .disabled(!engine.isActive && engine.phase == .work)

                Spacer(minLength: 0)
            }
            .layoutPriority(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .hoverCard(tint: engine.isRunning ? phaseTint : .white)
    }

    private func rightCard(phaseTint: Color) -> some View {
        let cycleSize = max(2, engine.sessionsBeforeLongBreak)
        let cycleProgress = engine.completedWorkSessions % cycleSize
        let showFullCycle = engine.phase == .longBreak

        return VStack(alignment: .leading, spacing: 8) {
            // Session dots + total completed sessions
            HStack(spacing: 6) {
                Text(L("Chu kỳ", "Cycle"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NotchPalette.textSecondary)
                    .lineLimit(1)
                    .fixedSize()

                HStack(spacing: 5) {
                    ForEach(0..<cycleSize, id: \.self) { index in
                        let filled = showFullCycle || index < cycleProgress
                        let activeCurrent = !showFullCycle && index == cycleProgress && engine.phase == .work && engine.isRunning
                        Circle()
                            .fill(
                                filled
                                    ? (showFullCycle ? NotchPalette.positive : NotchPalette.warning)
                                    : (activeCurrent ? NotchPalette.warning.opacity(0.35) : Color.white.opacity(0.16))
                            )
                            .overlay(
                                Circle().strokeBorder(
                                    activeCurrent ? NotchPalette.warning : Color.clear,
                                    lineWidth: 1.2
                                )
                            )
                            .frame(width: 8, height: 8)
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(engine.completedWorkSessions > 0 ? NotchPalette.warning : NotchPalette.textMuted)
                    Text("\(engine.completedWorkSessions)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                }
                .lineLimit(1)
                .fixedSize()
            }

            // Work duration preset chips
            VStack(alignment: .leading, spacing: 5) {
                Text(L("Phiên tập trung", "Focus length"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.textMuted)
                HStack(spacing: 5) {
                    ForEach(workPresets, id: \.self) { mins in
                        Button {
                            engine.workMinutes = mins
                        } label: {
                            Text(L("\(mins)p", "\(mins)m"))
                        }
                        .buttonStyle(NotchChipStyle(
                            selected: engine.workMinutes == mins,
                            tint: NotchPalette.accent,
                            size: .micro,
                            fixedWidth: 48
                        ))
                        .disabled(engine.isRunning && engine.phase == .work)
                    }
                }
            }

            // Auto-next toggle chip
            HStack(spacing: 6) {
                Button {
                    engine.autoStartNext.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: engine.autoStartNext ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(L("Tự chuyển phiên", "Auto-next"))
                    }
                }
                .buttonStyle(NotchChipStyle(
                    selected: engine.autoStartNext,
                    tint: NotchPalette.accent,
                    size: .micro
                ))

                Spacer(minLength: 0)

                Text(L("Nghỉ \(engine.shortBreakMinutes)p/\(engine.longBreakMinutes)p", "Break \(engine.shortBreakMinutes)m/\(engine.longBreakMinutes)m"))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .hoverCard(tint: engine.isRunning ? phaseTint : .white)
    }
}

struct EyeBreakNotchView: View {
    @ObservedObject var engine: EyeBreakEngine
    private let intervalPresets = [15, 20, 30, 45]

    @MainActor
    init(engine: EyeBreakEngine) {
        self.engine = engine
    }

    @MainActor
    init() {
        self.engine = .shared
    }

    var body: some View {
        let statusTint: Color = {
            if engine.isBreakActive { return NotchPalette.positive }
            if engine.pendingPrompt { return NotchPalette.warning }
            if engine.enabled { return NotchPalette.accent }
            return .white
        }()

        HStack(spacing: 12) {
            leftCard(statusTint: statusTint)
            rightCard(statusTint: statusTint)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: 148, alignment: .top)
    }

    private func leftCard(statusTint: Color) -> some View {
        let badgeSymbol: String = {
            if engine.isBreakActive { return "eye.fill" }
            if engine.pendingPrompt { return "eye.trianglebadge.exclamationmark" }
            return engine.enabled ? "eye" : "eye.slash"
        }()

        let badgeTitle: String = {
            if engine.isBreakActive { return L("Đang nghỉ mắt", "Resting eyes") }
            if engine.pendingPrompt { return L("Đến giờ nghỉ mắt", "Break due") }
            return engine.enabled ? L("Nhắc nghỉ mắt", "Eye Break") : L("Đang tắt", "Off")
        }()

        let badgeFg: Color = {
            if engine.isBreakActive { return NotchPalette.positive }
            if engine.pendingPrompt { return NotchPalette.warning }
            return engine.enabled ? NotchPalette.textPrimary : NotchPalette.textSecondary
        }()

        let badgeBg: Color = {
            if engine.isBreakActive { return NotchPalette.positive.opacity(0.18) }
            if engine.pendingPrompt { return NotchPalette.warning.opacity(0.18) }
            return engine.enabled ? NotchPalette.accent.opacity(0.22) : Color.white.opacity(0.08)
        }()

        return VStack(alignment: .leading, spacing: 7) {
            // Header row: status pill + today's completed count badge
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: badgeSymbol)
                        .font(.system(size: 10, weight: .semibold))
                    Text(badgeTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(badgeFg)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(badgeBg))

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(engine.breaksCompletedToday > 0 ? NotchPalette.positive : NotchPalette.textMuted)
                    Text(L("Hôm nay: \(engine.breaksCompletedToday)", "Today: \(engine.breaksCompletedToday)"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.07)))
            }

            // Countdown + contextual deferral/status hint
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if engine.isBreakActive {
                        NumericReadout(
                            text: formatClock(TimeInterval(engine.breakRemainingSeconds)),
                            template: "88:88",
                            alignment: .leading
                        )
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .foregroundStyle(NotchPalette.positive)

                        Text(L("Nhìn xa 6m", "Look 20 ft away"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(NotchPalette.positive.opacity(0.9))
                            .lineLimit(1)
                            .fixedSize()
                    } else {
                        TimelineView(.periodic(from: .now, by: engine.enabled ? 1.0 : 3600.0)) { _ in
                            NumericReadout(
                                text: formatClock(engine.secondsUntilNextBreak),
                                template: "88:88",
                                alignment: .leading
                            )
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .foregroundStyle(
                                engine.pendingPrompt
                                    ? NotchPalette.warning
                                    : (engine.enabled ? NotchPalette.textPrimary : NotchPalette.textMuted)
                            )
                        }

                        if let reason = engine.deferredReason, engine.enabled {
                            Text(reason)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(NotchPalette.warning)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else if engine.pendingPrompt {
                            Text(L("Nghỉ \(engine.breakDurationSeconds) giây", "Rest \(engine.breakDurationSeconds)s"))
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(NotchPalette.warning)
                                .lineLimit(1)
                                .fixedSize()
                        } else {
                            Text(
                                engine.enabled
                                    ? L("đến lần nghỉ tiếp", "until next break")
                                    : L("Bật nhắc mỗi \(engine.workIntervalMinutes)p", "Remind every \(engine.workIntervalMinutes)m")
                            )
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(NotchPalette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }

            // Action buttons
            HStack(spacing: 6) {
                Button {
                    engine.enabled.toggle()
                } label: {
                    Text(engine.enabled ? L("Tắt", "Off") : L("Bật", "Enable"))
                }
                .buttonStyle(NotchButtonStyle(engine.enabled ? .secondary : .primary, size: .compact))

                if engine.isBreakActive {
                    Button {
                        engine.skipBreak()
                    } label: {
                        Text(L("Kết thúc", "End"))
                    }
                    .buttonStyle(NotchButtonStyle(.destructive, size: .compact))
                } else {
                    Button {
                        engine.startBreakNow()
                    } label: {
                        Text(L("Nghỉ ngay", "Rest now"))
                    }
                    .buttonStyle(NotchButtonStyle(
                        engine.pendingPrompt ? .primary : .tinted,
                        tint: NotchPalette.positive,
                        size: .compact
                    ))

                    Button {
                        engine.snooze(minutes: 5)
                    } label: {
                        Text(L("+5p", "+5m"))
                    }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                    .disabled(!engine.enabled)

                    Button {
                        engine.skipBreak()
                    } label: {
                        Text(L("Đặt lại", "Reset"))
                    }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                    .disabled(!engine.enabled || (engine.activeWorkSeconds <= 0 && !engine.pendingPrompt))
                }

                Spacer(minLength: 0)
            }
            .layoutPriority(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .hoverCard(tint: statusTint)
    }

    private func rightCard(statusTint: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 5) {
                Text(L("Chu kỳ nhắc", "Interval"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.textMuted)
                HStack(spacing: 5) {
                    ForEach(intervalPresets, id: \.self) { mins in
                        Button {
                            engine.workIntervalMinutes = mins
                        } label: {
                            Text(L("\(mins)p", "\(mins)m"))
                        }
                        .buttonStyle(NotchChipStyle(
                            selected: engine.workIntervalMinutes == mins,
                            tint: NotchPalette.accent,
                            size: .micro,
                            fixedWidth: 48
                        ))
                    }
                }
            }

            Button {
                engine.showDimOverlay.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: engine.showDimOverlay ? "moon.fill" : "moon")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(L("Làm tối màn hình", "Dim overlay"))
                }
            }
            .buttonStyle(NotchChipStyle(
                selected: engine.showDimOverlay,
                tint: NotchPalette.accent,
                size: .micro
            ))

            Text(L("Quy tắc 20-20-20: mỗi 20 phút nhìn xa 6m trong 20 giây.", "20-20-20 Rule: every 20 min, look 20 ft away for 20 sec."))
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textMuted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 207, alignment: .leading)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .hoverCard(tint: statusTint)
    }
}


// MARK: - Banner nhắc Nghỉ mắt trên Tai thỏ

struct EyeBreakBannerContent: View {
    @ObservedObject private var eye = EyeBreakEngine.shared
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(NotchPalette.positive.opacity(0.20))
                    .frame(width: 40, height: 40)
                Image(systemName: "eye.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(NotchPalette.positive)
            }
            VStack(alignment: .leading, spacing: 2) {
                if eye.isBreakActive {
                    Text(L("Hãy nhìn ra xa ~6m · còn \(eye.breakRemainingSeconds)s", "Look 20 ft away · \(eye.breakRemainingSeconds)s left"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.positive)
                    Text(L("Thư giãn mắt trong vài giây để giảm mỏi", "Relax your eyes briefly to prevent strain"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                } else {
                    Text(L("Tới giờ nghỉ mắt \(eye.breakDurationSeconds) giây", "Time for a \(eye.breakDurationSeconds)s eye break"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text(L("Nhìn vào vật ở xa để mắt được thư giãn", "Look at something far away to rest your eyes"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if !eye.isBreakActive {
                    Button(L("Nghỉ ngay", "Start")) {
                        eye.startBreakNow()
                    }
                    .buttonStyle(NotchButtonStyle(.primary, tint: NotchPalette.positive, size: .compact))
                    Button(L("+1p", "+1m")) {
                        eye.snooze(minutes: 1)
                        onDismiss()
                    }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                    Button(L("+5p", "+5m")) {
                        eye.snooze(minutes: 5)
                        onDismiss()
                    }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                }
                NotchMiniIconButton(symbol: "xmark", size: 24, iconSize: 10, help: L("Bỏ qua", "Skip")) {
                    eye.skipBreak()
                    onDismiss()
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(minHeight: 54)
    }
}
