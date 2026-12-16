import AppKit
import Combine

/// Màn hình có đang được dùng không: tắt màn hình, khoá máy hay chuyển sang người dùng khác thì `isAwake = false`.
/// Các việc dò định kỳ chỉ phục vụ người đang nhìn (bộ nhớ tạm, Handoff…) dựa vào đây để nghỉ hẳn, khỏi đánh thức CPU vô ích.
@MainActor
final class ScreenActivity: ObservableObject {
    static let shared = ScreenActivity()

    @Published private(set) var isAwake = true

    private var displaysAsleep = false
    private var locked = false
    private var sessionInactive = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private init() {
        let ws = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()
        observe(ws, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
        observe(ws, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false }
        observe(ws, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        observe(ws, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        observe(dnc, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        observe(dnc, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ apply: @escaping @MainActor (ScreenActivity) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                apply(self)
                self.update()
            }
        }
        observers.append((center, token))
    }

    private func update() {
        let awake = !displaysAsleep && !locked && !sessionInactive
        if awake != isAwake { isAwake = awake }
    }
}
