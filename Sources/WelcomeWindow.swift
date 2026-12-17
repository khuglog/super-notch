// Super Notch — Màn chào lần đầu (chỉ cho người cài mới): chào mừng, chọn chức năng, cấp quyền, sẵn sàng.
//
// Cửa sổ macOS chuẩn 720 × 540 (Panel, không đổi cỡ), 4 bước có thanh tiến trình trên cùng và Quay lại / Tiếp.
// Lựa chọn ở bước 2 chỉ ghi vào `FeatureCenter` khi bấm Tiếp; bước 3 chỉ hỏi quyền mà khối đã chọn cần.
// Nút dùng `.glassButton`, chip dùng `WindowChipStyle`, thẻ dùng `WindowRowButtonStyle`; chuyển động chỉ qua `HoverAnim`.

import AppKit
import SwiftUI

// MARK: - Luật hiện màn chào (hàm thuần, có kiểm thử)

enum WelcomeFlow {
    /// Cùng phép thử với `loginDefaultPending`: những khoá này chưa từng được ghi nghĩa là máy mới cài.
    nonisolated static let freshInstallKeys = ["lastUpdateCheck", "tipsShown", "shelf", "notes", "defaultTab"]
    nonisolated static let shownKey = "welcomeShown"
    nonisolated static var windowTitle: String { L("Super Notch · Chào mừng", "Super Notch · Welcome") }

    nonisolated static func isFreshInstall(_ d: UserDefaults = .standard) -> Bool {
        freshInstallKeys.allSatisfy { d.object(forKey: $0) == nil }
    }

    /// Gọi đúng một lần lúc mở app, trước khi app ghi bất kỳ khoá nào ở trên.
    /// Trả true = lần này hiện màn chào (máy mới). Người đang dùng bản cũ được đánh dấu "đã xong" ngay, không bao giờ thấy.
    nonisolated static func claimFirstRun(_ d: UserDefaults = .standard) -> Bool {
        if d.object(forKey: shownKey) != nil { return false }
        let fresh = isFreshInstall(d)
        d.set(true, forKey: shownKey)
        return fresh
    }
}

// MARK: - Bộ chọn nhanh ở bước 2

enum WelcomePreset {
    case full, light, custom

    /// Đủ 11 khối → Đầy đủ; đúng bộ Gọn nhẹ → Gọn nhẹ; còn lại là tự chọn (không chip nào sáng).
    static func detect(_ s: Set<Feature>) -> WelcomePreset {
        if s == Set(Feature.allCases) { return .full }
        if s == Feature.lightPreset { return .light }
        return .custom
    }

    var features: Set<Feature>? {
        switch self {
        case .full: return Set(Feature.allCases)
        case .light: return Feature.lightPreset
        case .custom: return nil
        }
    }
}

// MARK: - Trạng thái các bước

@MainActor
final class WelcomeModel: ObservableObject {
    static let shared = WelcomeModel()
    static let stepCount = 4
    static let featuresStep = 1
    static let permissionsStep = 2

    @Published var step = 0
    /// Lựa chọn ở bước 2, chỉ ghi vào `FeatureCenter` khi bấm Tiếp. Đóng giữa chừng thì giữ nguyên trạng thái cũ.
    @Published var draft: Set<Feature>
    /// Trạng thái gốc mà bản nháp xuất phát (lúc mở / lần ghi trước). Khi ghi chỉ áp phần người dùng đổi so với
    /// mốc này lên `center.enabled` hiện tại, nên công tắc vừa đổi trong Cài đặt lúc màn chào đang mở không bị đè.
    private var baseline: Set<Feature>
    /// Hướng chuyển bước, để bước mới trượt vào từ đúng phía.
    @Published private(set) var forward = true

    /// Nguồn trạng thái thật (`.shared` trong app, bản riêng khi kiểm thử). Bước 4 đọc từ đây.
    let center: FeatureCenter
    private var monitoring = false

    init(center: FeatureCenter) {
        self.center = center
        draft = center.enabled
        baseline = center.enabled
    }

    convenience init() { self.init(center: .shared) }

    func next() {
        if step == Self.featuresStep { commitDraft() }
        forward = true
        step = min(step + 1, Self.stepCount - 1)
    }

    func back() {
        forward = false
        step = max(step - 1, 0)
    }

    /// Mở lại từ đầu (lần đầu cài hoặc "Xem lại màn chào"): bước 1, bản nháp = trạng thái hiện tại.
    func reset() {
        step = 0
        forward = true
        draft = center.enabled
        baseline = center.enabled
        setMonitoring(false)
    }

    /// enabled' = (hiện tại − khối người dùng tắt) ∪ khối người dùng bật; `apply` chuẩn hoá kết quả.
    /// Sau khi ghi, bản nháp và mốc theo đúng trạng thái thật (có thể khác bản nháp nếu Cài đặt vừa đổi khối khác),
    /// để bước 3 và 4 hiện đúng những gì đang bật.
    func commitDraft() {
        let turnedOff = baseline.subtracting(draft)
        let turnedOn = draft.subtracting(baseline)
        center.apply(center.enabled.subtracting(turnedOff).union(turnedOn))
        draft = center.enabled
        baseline = draft
    }

    /// Bật / tắt một thẻ. Trả false khi bị chặn (bỏ chọn khối cố định cuối cùng).
    @discardableResult
    func toggle(_ f: Feature) -> Bool {
        if draft.contains(f) {
            guard FeatureRules.canDisable(f, enabled: draft) else { return false }
            draft.remove(f)
        } else {
            draft.insert(f)
        }
        return true
    }

    func applyPreset(_ p: WelcomePreset) {
        if let s = p.features { draft = s }
    }

    /// Chỉ dò trạng thái quyền lúc đang ở bước Quyền và cửa sổ còn mở (bật / tắt cân bằng nhau dù gọi nhiều lần).
    func setMonitoring(_ on: Bool) {
        guard monitoring != on else { return }
        monitoring = on
        PermissionCenter.shared.setInteractiveMonitoring(on)
    }
}

// MARK: - Câu chữ ngắn cho thẻ ở màn chào

extension Feature {
    /// Một dòng thật ngắn cho thẻ 4 cột ở màn chào (bản đầy đủ `blurb` dùng trong Cài đặt).
    var welcomeBlurb: String {
        switch self {
        case .media: return L("Nhạc đang phát, lời bài", "Now playing & lyrics")
        case .shelf: return L("Thả file, kéo đi sau", "Drop files, drag later")
        case .clipboard: return L("Lịch sử copy, dán nhanh", "Copy history, quick paste")
        case .capture: return L("Chụp, quay, lấy chữ", "Screenshots & recording")
        case .notes: return L("Ghi nhanh, lịch họp", "Quick notes, meetings")
        case .translate: return L("Bôi đen là dịch", "Translate any selection")
        case .timer: return L("Hẹn giờ, Pomodoro", "Timers & Pomodoro")
        case .windows: return L("Xếp cửa sổ gọn gàng", "Snap windows in place")
        case .display: return L("Độ sáng, làm mờ", "Brightness & dimming")
        case .system: return L("CPU, RAM, ổ đĩa, mạng", "CPU, memory, network")
        case .cleaner: return L("Gỡ app, dọn rác", "Uninstall, clear junk")
        }
    }
}

/// Một quyền trong bước Quyền, kèm một câu nói rõ vì sao cần.
struct WelcomePermission: Identifiable {
    let kind: PermissionKind
    let why: String
    var id: String { kind.rawValue }

    static var all: [WelcomePermission] {
        [
            WelcomePermission(kind: .accessibility,
                              why: L("Để dịch chữ bạn bôi đen, xếp cửa sổ và cắt dán file.",
                                     "To translate selected text, arrange windows and cut and paste files.")),
            WelcomePermission(kind: .screenRecording,
                              why: L("Để chụp và quay màn hình.",
                                     "To take screenshots and record your screen.")),
            WelcomePermission(kind: .calendar,
                              why: L("Để hiện lịch họp hôm nay và báo trước giờ họp.",
                                     "To show today's meetings and warn you before they start.")),
        ]
    }

    /// Chỉ những quyền mà các khối đã chọn cần, theo thứ tự của `FeatureRules.requiredPermissions`.
    static func required(for draft: Set<Feature>) -> [WelcomePermission] {
        FeatureRules.requiredPermissions(draft).compactMap { kind in all.first { $0.kind == kind } }
    }

    /// Các khối đã chọn dùng quyền này (thứ tự như tai thỏ).
    func usedBy(_ draft: Set<Feature>) -> [Feature] {
        Feature.allCases.filter { draft.contains($0) && FeatureRules.requiredPermissions([$0]).contains(kind) }
    }

    var title: String {
        switch kind {
        case .accessibility: return L("Trợ năng", "Accessibility")
        case .screenRecording: return L("Ghi màn hình", "Screen Recording")
        case .calendar: return L("Lịch", "Calendar")
        default: return kind.title
        }
    }
}

// MARK: - Cửa sổ

struct WelcomeView: View {
    @ObservedObject private var flow = WelcomeModel.shared
    @ObservedObject private var perms = PermissionCenter.shared
    /// Chỉ để vẽ lại khi khối đổi (bước 4 đọc `flow.center`, trong app chính là `FeatureCenter.shared`).
    @ObservedObject private var features = FeatureCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var illustrationOpen: Bool
    /// Thẻ vừa bị chặn bỏ chọn: lắc nhẹ một cái và hiện dòng nhắc thay bộ đếm.
    @State private var nudged: Feature?
    @State private var blockedHint = false
    @State private var hintToken = 0

    /// Bản chụp thử tắt dò quyền và chuyển động để ảnh ra giống nhau mỗi lần.
    var liveMonitoring = true
    var animates = true

    /// Cỡ trọn cửa sổ, kể cả dải tiêu đề trong suốt: Panel bỏ vùng an toàn của thanh tiêu đề (`ignoresTitlebarSafeArea`)
    /// nên cửa sổ đúng 720 × 540. Nút đèn giao thông (y < 28) nằm trên thanh tiến trình (y 40–60) nên không đè nhau.
    static let size = CGSize(width: 720, height: 540)

    init(liveMonitoring: Bool = true, animates: Bool = true, illustrationOpen: Bool = false) {
        self.liveMonitoring = liveMonitoring
        self.animates = animates
        _illustrationOpen = State(initialValue: illustrationOpen)
    }

    var body: some View {
        VStack(spacing: 0) {
            progressBar
                .padding(.bottom, 20)
            ZStack(alignment: .top) {
                switch flow.step {
                case 0: stepWelcome.transition(stepTransition)
                case 1: stepFeatures.transition(stepTransition)
                case 2: stepPermissions.transition(stepTransition)
                default: stepReady.transition(stepTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
                .padding(.top, 14)
        }
        .padding(.horizontal, 36)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(animates ? HoverAnim.layout : nil, value: flow.step)
        .onChange(of: flow.step) { _, step in
            if liveMonitoring { flow.setMonitoring(step == WelcomeModel.permissionsStep) }
        }
        .onDisappear { flow.setMonitoring(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.title == WelcomeFlow.windowTitle { flow.setMonitoring(false) }
        }
    }

    /// Bước mới trượt nhẹ vào từ phía đang đi tới; Giảm chuyển động thì chỉ mờ dần.
    private var stepTransition: AnyTransition {
        guard animates else { return .identity }
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: flow.forward ? 18 : -18)),
                           removal: .opacity)
    }

    private var motion: Bool { animates && !reduceMotion }

    // MARK: Khung chung

    private static var stepTitles: [String] {
        [L("Chào mừng", "Welcome"), L("Chức năng", "Features"), L("Quyền", "Permissions"), L("Sẵn sàng", "Ready")]
    }

    /// ① Chào mừng ── ② Chức năng ── ③ Quyền ── ④ Sẵn sàng
    private var progressBar: some View {
        HStack(spacing: 10) {
            ForEach(0..<WelcomeModel.stepCount, id: \.self) { i in
                progressItem(i)
                if i < WelcomeModel.stepCount - 1 {
                    Rectangle()
                        .fill(i < flow.step ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.14))
                        .frame(width: 44, height: 1)
                }
            }
        }
        .frame(height: 20)
        .frame(maxWidth: .infinity)
        .animation(animates ? HoverAnim.layout : nil, value: flow.step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Bước \(flow.step + 1) trên \(WelcomeModel.stepCount): \(Self.stepTitles[flow.step])",
                              "Step \(flow.step + 1) of \(WelcomeModel.stepCount): \(Self.stepTitles[flow.step])"))
    }

    private func progressItem(_ i: Int) -> some View {
        let current = i == flow.step
        let passed = i < flow.step
        return HStack(spacing: 7) {
            ZStack {
                if current {
                    Circle().fill(Color.accentColor)
                    Text("\(i + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                } else if passed {
                    Circle().fill(Color.accentColor.opacity(0.16))
                    Circle().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                } else {
                    Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1)
                    Text("\(i + 1)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary.opacity(0.5))
                }
            }
            .frame(width: 20, height: 20)
            Text(Self.stepTitles[i])
                .font(.system(size: 12, weight: current ? .semibold : .medium))
                .foregroundStyle(current ? Color.primary : (passed ? Color.accentColor : Color.secondary.opacity(0.5)))
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func header(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 5) {
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(L("Quay lại", "Back")) { flow.back() }
                .glassButton()
                .opacity(flow.step == 0 ? 0 : 1)
                .disabled(flow.step == 0)
                .accessibilityHidden(flow.step == 0)
            Spacer(minLength: 0)
            if flow.step == WelcomeModel.stepCount - 1 {
                Button {
                    AppDelegate.shared?.tryNotchFromWelcome()
                } label: {
                    Label(L("Mở thử tai thỏ", "Open the notch"), systemImage: "cursorarrow.rays")
                }
                .glassButton()
            }
            primaryButton
        }
        .frame(height: 28)
    }

    private var primaryButton: some View {
        let last = flow.step == WelcomeModel.stepCount - 1
        let title: String = {
            switch flow.step {
            case 0: return L("Bắt đầu", "Get started")
            case WelcomeModel.stepCount - 1: return L("Xong", "Done")
            default: return L("Tiếp", "Next")
            }
        }()
        return Button(title) {
            if last { AppDelegate.shared?.closeWelcome() } else { flow.next() }
        }
        .glassButton(prominent: true)
        .keyboardShortcut(.defaultAction)
    }

    // MARK: Bước 1: chào mừng

    private var stepWelcome: some View {
        VStack(spacing: 0) {
            AppIconView(size: 88)
                .background {
                    // Quầng sáng màu nhấn mờ phía sau biểu tượng.
                    RadialGradient(colors: [Color.accentColor.opacity(0.35), Color.accentColor.opacity(0)],
                                   center: .center, startRadius: 0, endRadius: 90)
                        .frame(width: 200, height: 200)
                        .blur(radius: 12)
                        .allowsHitTesting(false)
                }
            Text(L("Chào mừng đến với Super Notch", "Welcome to Super Notch"))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .lineLimit(1)
                .padding(.top, 16)
            Text(L("Mọi công cụ bạn cần, ngay trên tai thỏ.", "Everything you need, right in the notch."))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .padding(.top, 5)
            howToOpenCard
                .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var howToOpenCard: some View {
        HStack(spacing: 22) {
            WelcomeMacIllustration(open: illustrationOpen, animates: animates)
                .scaleEffect(0.8)
                .frame(width: 234, height: 124)
                .task {
                    // Giảm chuyển động thì để hình đứng yên (chữ bên cạnh đã nói cách mở).
                    guard motion else { return }
                    // Con trỏ lên tai thỏ, bảng thả xuống, rồi thu lại: lặp để người xem hiểu cách mở.
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        illustrationOpen = true
                        try? await Task.sleep(nanoseconds: 2_600_000_000)
                        illustrationOpen = false
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                if Prefs.openMode != .hotkey {
                    howToRow(symbol: "cursorarrow.rays") {
                        Text(L("Rê chuột lên tai thỏ", "Move your pointer up to the notch"))
                            .font(.system(size: 13, weight: .semibold))
                        Text(L("Mac không có tai thỏ: rê lên giữa mép trên.",
                               "No notch? Go to the middle of the top edge."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                shortcutRow
                Button {
                    AppDelegate.shared?.tryNotchFromWelcome()
                } label: {
                    Label(L("Thử ngay", "Try it now"), systemImage: "sparkles")
                }
                .glassButton()
                .padding(.leading, 38)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(width: 600)
        .softCard(cornerRadius: 16)
    }

    private func howToRow<Content: View>(symbol: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            WelcomeIconTile(symbol: symbol, size: 26)
            VStack(alignment: .leading, spacing: 2) { content() }
        }
    }

    /// Phím tắt thật của người dùng (có thể đã đổi trong Cài đặt): từ mục đầu tới mục cuối.
    @ViewBuilder
    private var shortcutRow: some View {
        let combos = Self.openShortcuts()
        if let first = combos.first {
            howToRow(symbol: "keyboard") {
                HStack(spacing: 5) {
                    Text(Prefs.openMode == .hotkey ? L("Bấm", "Press") : L("Hoặc bấm", "Or press"))
                    KeyCap(text: first)
                    if let last = combos.last, last != first {
                        Text("–")
                        KeyCap(text: last)
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                Text(L("để mở thẳng từng mục", "to jump straight to a section"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @MainActor
    static func openShortcuts() -> [String] {
        // `HotkeyCenter.isEnabled` đã bỏ phím của khối đang tắt.
        Tab.permanentTabs.compactMap { tab in
            guard let action = HotAction(rawValue: tab.rawValue), HotkeyCenter.isEnabled(action) else { return nil }
            return HotkeyCenter.combo(action)?.display
        }
    }

    // MARK: Bước 2: chọn chức năng

    private static let lockedHelp = L("Cần giữ ít nhất một chức năng", "Keep at least one feature on")

    private var stepFeatures: some View {
        VStack(spacing: 0) {
            header(L("Chọn những gì bạn cần", "Pick what you need"),
                   L("Tắt bớt để app nhẹ và đỡ tốn pin. Đổi lại bất cứ lúc nào trong Cài đặt.",
                     "Switch off what you don't need to save battery. Change it anytime in Settings."))
            HStack(spacing: 8) {
                presetChip(.full, title: L("Đầy đủ", "Everything"), symbol: "square.grid.2x2")
                presetChip(.light, title: L("Gọn nhẹ", "Essentials"), symbol: "leaf")
                Spacer(minLength: 8)
                ZStack(alignment: .trailing) {
                    if blockedHint {
                        Label(Self.lockedHelp, systemImage: "exclamationmark.circle")
                            .foregroundStyle(NotchPalette.warning)
                            .transition(.opacity)
                    } else {
                        Text(L("Đã chọn \(flow.draft.count)/\(Feature.allCases.count)",
                               "\(flow.draft.count) of \(Feature.allCases.count) selected"))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .transition(.opacity)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.top, 14)
            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Feature.allCases) { f in
                    featureCard(f)
                }
            }
            .padding(.top, 12)
        }
    }

    private func presetChip(_ p: WelcomePreset, title: String, symbol: String) -> some View {
        let selected = WelcomePreset.detect(flow.draft) == p
        return Button {
            withAnimation(animates ? HoverAnim.micro : nil) { flow.applyPreset(p) }
        } label: {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(WindowChipStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func featureCard(_ f: Feature) -> some View {
        let on = flow.draft.contains(f)
        let locked = on && !FeatureRules.canDisable(f, enabled: flow.draft)
        return Button {
            pick(f)
        } label: {
            WelcomeFeatureCard(feature: f, on: on)
        }
        .buttonStyle(WindowRowButtonStyle(cornerRadius: 12))
        .offset(x: nudged == f ? 6 : 0)
        .help(locked ? Self.lockedHelp : "")
        .accessibilityLabel(f.title)
        .accessibilityValue(on ? L("Đã chọn", "Selected") : L("Chưa chọn", "Not selected"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pick(_ f: Feature) {
        var blocked = false
        withAnimation(animates ? HoverAnim.micro : nil) { blocked = !flow.toggle(f) }
        guard blocked else { return }
        // Bỏ chọn thẻ cuối bị chặn: nhích ngang một chút rồi bật về (bỏ qua khi Giảm chuyển động), kèm dòng nhắc.
        hintToken += 1
        let token = hintToken
        withAnimation(animates ? HoverAnim.micro : nil) { blockedHint = true }
        if motion {
            withAnimation(HoverAnim.micro) { nudged = f }
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            withAnimation(HoverAnim.layout) { nudged = nil }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if hintToken == token { withAnimation(HoverAnim.micro) { blockedHint = false } }
        }
    }

    // MARK: Bước 3: quyền

    private var stepPermissions: some View {
        let needed = WelcomePermission.required(for: flow.draft)
        return VStack(spacing: 0) {
            header(L("Cấp vài quyền khi cần", "Allow a few things when you need them"),
                   needed.isEmpty
                       ? L("Super Notch chỉ hỏi quyền mà chức năng bạn chọn cần.", "Super Notch only asks for what your features need.")
                       : L("Không cấp cũng không sao, các mục khác vẫn dùng được. Cấp sau ở Cài đặt.",
                           "Skipping is fine, everything else still works. You can allow them later in Settings."))
            if needed.isEmpty {
                VStack(spacing: 0) {
                    Image(systemName: "checkmark.seal")
                        .font(.system(size: 42, weight: .regular))
                        .foregroundStyle(NotchPalette.positive)
                    Text(L("Không cần cấp quyền nào cho lựa chọn của bạn.", "Nothing to allow for what you picked."))
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.top, 14)
                    Text(L("Bật thêm chức năng sau này thì cấp quyền trong Cài đặt.",
                           "Turn on more features later and allow them in Settings."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .padding(.vertical, 40)
                .frame(maxWidth: 600)
                .softCard(cornerRadius: 16)
                .padding(.top, 22)
            } else {
                VStack(spacing: 10) {
                    ForEach(needed) { item in
                        permissionRow(item)
                    }
                }
                .frame(maxWidth: 600)
                .padding(.top, 22)
            }
        }
        .onAppear {
            if liveMonitoring { flow.setMonitoring(true) }
        }
    }

    private func permissionRow(_ item: WelcomePermission) -> some View {
        let granted = perms.state(for: item.kind).isGranted
        return HStack(spacing: 12) {
            WelcomeIconTile(symbol: item.kind.symbol, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.system(size: 13, weight: .semibold))
                Text(item.why)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Text(L("Dùng cho", "Used by"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                    ForEach(item.usedBy(flow.draft)) { f in
                        WelcomeFeatureTag(feature: f, compact: true)
                    }
                }
                .padding(.top, 3)
            }
            Spacer(minLength: 8)
            if granted {
                Label(L("Đã cấp", "Allowed"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.positive)
                    .lineLimit(1)
                    .fixedSize()
            } else {
                Text(L("Chưa cấp", "Not yet"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NotchPalette.warning)
                    .lineLimit(1)
                    .fixedSize()
                Button(L("Cấp quyền", "Allow")) {
                    PermissionCenter.shared.request(kind: item.kind, collapseNotch: false)
                }
                .glassButton()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .softCard(cornerRadius: 14)
    }

    // MARK: Bước 4: sẵn sàng

    private var stepReady: some View {
        let center = flow.center
        let on = Feature.allCases.filter { center.isEnabled($0) }
        return VStack(spacing: 0) {
            WelcomeReadyCheck(animates: motion)
            Text(L("Mọi thứ đã sẵn sàng", "You're all set"))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .padding(.top, 14)
            Text(L("Bật / tắt chức năng bất cứ lúc nào trong Cài đặt → Chức năng.",
                   "Turn features on or off anytime in Settings → Features."))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.top, 5)
            WelcomeCenteredFlow(spacing: 6, lineSpacing: 6) {
                ForEach(on) { f in
                    WelcomeFeatureTag(feature: f, compact: false)
                }
            }
            .frame(maxWidth: 600)
            .padding(.top, 18)
            VStack(alignment: .leading, spacing: 10) {
                if Prefs.openMode != .hotkey {
                    tipRow(symbol: "cursorarrow.rays") {
                        Text(L("Rê chuột lên tai thỏ để mở", "Move your pointer to the notch to open it"))
                    }
                }
                if center.isEnabled(.shelf) {
                    tipRow(symbol: "tray.and.arrow.down") {
                        Text(L("Kéo file vào tai thỏ để cất lên Kệ", "Drag files onto the notch to keep them on the Shelf"))
                    }
                }
                let combos = Self.openShortcuts()
                if let first = combos.first {
                    // Phím thật của người dùng (có thể đã đổi trong Cài đặt), giống bước 1.
                    tipRow(symbol: "keyboard") {
                        HStack(spacing: 5) {
                            KeyCap(text: first)
                            if let last = combos.last, last != first {
                                Text("–")
                                KeyCap(text: last)
                            }
                            Text(L("để mở thẳng một mục", "to jump straight to a section"))
                        }
                    }
                }
            }
            .font(.system(size: 13))
            .fixedSize()
            .padding(.leading, 16)
            .padding(.trailing, 24)
            .padding(.vertical, 14)
            .frame(minWidth: 360, alignment: .leading)
            .softCard(cornerRadius: 14)
            .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tipRow<Content: View>(symbol: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            WelcomeIconTile(symbol: symbol, size: 26)
            content()
        }
    }
}

// MARK: - Các mảnh giao diện nhỏ

/// Ô icon bo góc nền màu nhấn nhạt (giống thẻ ở Cài đặt → Chức năng).
private struct WelcomeIconTile: View {
    let symbol: String
    var size: CGFloat = 30
    var on = true

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(on ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.07))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
            }
    }
}

/// Thẻ một khối ở bước 2: ô icon, tên, mô tả một dòng, dấu tick góc phải. Bỏ chọn thì mờ và tick rỗng.
private struct WelcomeFeatureCard: View {
    let feature: Feature
    let on: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                WelcomeIconTile(symbol: feature.symbol, size: 30, on: on)
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(on ? Color.accentColor : Color.secondary.opacity(0.6))
            }
            Text(feature.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.top, 9)
            Text(feature.welcomeBlurb)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.top, 2)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 90)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(on ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(on ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
        }
        .opacity(on ? 1 : 0.5)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Nhãn tĩnh (không bấm được) cho một khối: icon + tên.
private struct WelcomeFeatureTag: View {
    let feature: Feature
    let compact: Bool

    var body: some View {
        HStack(spacing: compact ? 3 : 5) {
            Image(systemName: feature.symbol)
                .font(.system(size: compact ? 9 : 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(feature.title)
                .font(.system(size: compact ? 10.5 : 12, weight: .medium))
                .foregroundStyle(compact ? Color.secondary : Color.primary)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, compact ? 6 : 9)
        .padding(.vertical, compact ? 2 : 4.5)
        .background(RoundedRectangle(cornerRadius: compact ? 5 : 8, style: .continuous).fill(Color.primary.opacity(compact ? 0.05 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: compact ? 5 : 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

/// Dấu tick lớn ở bước 4, nảy nhẹ khi hiện (`HoverAnim.drop`); tắt chuyển động thì hiện thẳng.
private struct WelcomeReadyCheck: View {
    let animates: Bool
    @State private var popped: Bool

    init(animates: Bool) {
        self.animates = animates
        _popped = State(initialValue: !animates)
    }

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 56, weight: .regular))
            .foregroundStyle(NotchPalette.positive)
            .background {
                RadialGradient(colors: [NotchPalette.positive.opacity(0.28), NotchPalette.positive.opacity(0)],
                               center: .center, startRadius: 0, endRadius: 64)
                    .frame(width: 140, height: 140)
                    .blur(radius: 8)
                    .allowsHitTesting(false)
            }
            .scaleEffect(popped ? 1 : 0.55)
            .opacity(popped ? 1 : 0)
            .onAppear {
                guard animates, !popped else { return }
                withAnimation(HoverAnim.drop) { popped = true }
            }
            .accessibilityHidden(true)
    }
}

/// Hàng tự xuống dòng, mỗi dòng canh giữa (chip các khối đã bật ở bước 4).
private struct WelcomeCenteredFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    private func lines(_ subviews: Subviews, maxWidth: CGFloat) -> [[(Int, CGSize)]] {
        var out: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, sub) in subviews.enumerated() {
            let s = sub.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxWidth {
                out.append([])
                x = 0
            }
            out[out.count - 1].append((i, s))
            x += s.width + spacing
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = lines(subviews, maxWidth: maxWidth)
        var height: CGFloat = 0, widest: CGFloat = 0
        for (n, row) in rows.enumerated() {
            let w = row.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(row.count - 1, 0))
            widest = max(widest, w)
            height += (row.map(\.1.height).max() ?? 0) + (n > 0 ? lineSpacing : 0)
        }
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in lines(subviews, maxWidth: bounds.width) {
            let w = row.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(row.count - 1, 0))
            let h = row.map(\.1.height).max() ?? 0
            var x = bounds.minX + (bounds.width - w) / 2
            for (i, s) in row {
                subviews[i].place(at: CGPoint(x: x, y: y + (h - s.height) / 2), anchor: .topLeading, proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += h + lineSpacing
        }
    }
}

/// Phím tắt vẽ như một phím bấm nhỏ.
private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
    }
}

// MARK: - Hình minh hoạ: MacBook có tai thỏ

private struct WelcomeMacIllustration: View {
    let open: Bool
    let animates: Bool

    private let bezel = Color(white: 0.10)

    var body: some View {
        ZStack(alignment: .top) {
            // Thân máy
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(bezel)
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.52, blue: 0.86), Color(red: 0.62, green: 0.42, blue: 0.80)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .padding(6)
                    // Vài cửa sổ mờ phía sau cho giống màn hình thật
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 96, height: 60)
                        .offset(x: -52, y: 84)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 86, height: 50)
                        .offset(x: 56, y: 76)
                    notchAndPanel
                    cursor
                }
                .frame(width: 252, height: 146)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.58)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 292, height: 8)
            }
        }
        .animation(animates ? HoverAnim.layout : nil, value: open)
    }

    /// Tai thỏ đen ở giữa mép trên; khi mở thì thả xuống thành một bảng nhỏ có vài biểu tượng.
    private var notchAndPanel: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: open ? 16 : 7, bottomTrailingRadius: open ? 16 : 7)
            .fill(Color.black)
            .frame(width: open ? 176 : 50, height: open ? 70 : 13)
            .overlay(alignment: .top) {
                if open {
                    VStack(spacing: 8) {
                        HStack(spacing: 9) {
                            ForEach(0..<5, id: \.self) { i in
                                Circle()
                                    .fill(i == 2 ? Color.accentColor : Color.white.opacity(0.28))
                                    .frame(width: 11, height: 11)
                            }
                        }
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.20)).frame(width: 130, height: 6)
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.12)).frame(width: 100, height: 6)
                    }
                    .padding(.top, 15)
                    .transition(.opacity)
                }
            }
    }

    private var cursor: some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 19, weight: .regular))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 1.5, x: 0.5, y: 1)
            .offset(x: open ? 14 : 78, y: open ? 5 : 100)
    }
}

// MARK: - Nối với AppDelegate

extension AppDelegate {
    /// Mở màn chào từ đầu (lần đầu cài, hoặc người dùng bấm "Xem lại màn chào" trong Mẹo dùng).
    func showWelcome(attention: Bool = false) {
        controller.collapse(restoreFocus: false)
        WelcomeModel.shared.reset()
        welcomePanel.show(attention: attention)
    }

    func closeWelcome() {
        WelcomeModel.shared.setMonitoring(false)
        welcomePanel.close()
    }

    /// Nút "Thử ngay": mở tai thỏ thật y như bấm phím tắt, để người mới thấy nó trông thế nào.
    func tryNotchFromWelcome() {
        if model.hidden { toggleHidden() }
        controller.expand(tab: nil, byKeyboard: true)
    }
}
