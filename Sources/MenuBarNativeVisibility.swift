// Super Notch — Thu gọn biểu tượng thanh menu trên macOS 27 bằng giới hạn hiển thị của chính macOS.

import AppKit
import ApplicationServices

/// macOS 27 vẽ cả thanh menu trong một cửa sổ và đá ra mọi status item bị giãn quá rộng, nên kỹ thuật
/// "vạch ngăn giãn rộng đẩy icon ra ngoài màn hình" không còn dùng được (đo trên máy: vạch > nửa màn hình bị bỏ qua,
/// vạch nhỏ hơn thì icon bị dồn vào nút « của macOS).
/// Thay vào đó dùng framework riêng MenuBarClientCore — chế độ làm bài thi của macOS 27, cho phép giới hạn thanh menu
/// theo danh sách app: chỉ app trong danh sách giữ icon, macOS ẩn phần còn lại và tự xếp lại thanh menu.
/// Cùng cách Hidden Bar (MIT, github.com/dwarvesf/hidden) dùng. Tên lớp / selector tra lúc chạy: bản macOS nào đổi
/// API thì `isAvailable` trả false và app quay về kỹ thuật vạch ngăn.
@MainActor
enum NativeMenuBarVisibility {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"
    private static let configurationClassName = "MBAssessmentModeConfiguration"
    private static let assertionClassName = "MBAssessmentModeAssertion"
    private static let allocSelector = NSSelectorFromString("alloc")
    private static let initSelector = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
    private static let activateSelector = NSSelectorFromString("activateWithConfiguration:completionHandler:")
    private static let invalidateSelector = NSSelectorFromString("invalidate")
    /// Mã các mục của chính macOS (đồng hồ, Wi‑Fi, Trung tâm điều khiển…): luôn giữ lại, như Hidden Bar.
    private static let systemItemsToKeep: [NSNumber] = (0..<64).map { NSNumber(value: $0) }

    static let isAvailable: Bool = {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27,
              dlopen(frameworkPath, RTLD_NOW | RTLD_LOCAL) != nil,
              let configuration = NSClassFromString(configurationClassName),
              let assertion = NSClassFromString(assertionClassName) else {
            return false
        }
        return class_respondsToSelector(configuration, initSelector)
            && class_respondsToSelector(assertion, activateSelector)
            && class_respondsToSelector(assertion, invalidateSelector)
    }()

    /// Chỉ giữ icon của các app trong danh sách. `completion` chạy trên main với assertion (giữ nó để duy trì việc ẩn,
    /// huỷ bằng `invalidate`) hoặc nil khi macOS từ chối. macOS tự bỏ giới hạn khi tiến trình thoát.
    static func activate(allowedBundleIdentifiers: [String], completion: @escaping @MainActor (NSObject?) -> Void) {
        guard isAvailable,
              let configurationClass = NSClassFromString(configurationClassName) as? NSObject.Type,
              let assertionClass = NSClassFromString(assertionClassName) as? NSObject.Type else {
            completion(nil)
            return
        }
        // alloc trả +1 mà Swift không giữ; init nhận lại đúng phần +1 đó và trả về +1 mà Swift giữ.
        guard let allocated = configurationClass.perform(allocSelector)?.takeUnretainedValue() as? NSObject,
              let configuration = allocated.perform(
                initSelector,
                with: systemItemsToKeep as NSArray,
                with: allowedBundleIdentifiers as NSArray
              )?.takeRetainedValue() as? NSObject else {
            completion(nil)
            return
        }
        let assertion = assertionClass.init()
        let handler: @convention(block) (NSError?) -> Void = { error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let error {
                        NSLog("MenuBarHider: macOS refused the menu bar restriction: \(error.localizedDescription)")
                    }
                    completion(error == nil ? assertion : nil)
                }
            }
        }
        _ = assertion.perform(activateSelector, with: configuration, with: unsafeBitCast(handler, to: AnyObject.self))
    }

    static func invalidate(_ assertion: NSObject) {
        guard assertion.responds(to: invalidateSelector) else { return }
        _ = assertion.perform(invalidateSelector)
    }
}

/// Đọc icon thanh menu của mọi app qua Trợ năng (AXExtrasMenuBar) để biết app nào nằm bên phải nút thu gọn.
enum MenuBarStatusItemInventory {
    private static let messagingTimeout: Float = 0.15

    /// Bundle id các app được giữ icon khi thu gọn: app có icon nằm bên phải `boundaryX` (toạ độ màn hình),
    /// app của chính macOS, app không đọc được (để không ẩn nhầm), và Super Notch. Chạy nền, trả kết quả trên main.
    static func allowedBundleIdentifiers(rightOf boundaryX: CGFloat, completion: @escaping @MainActor ([String]) -> Void) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundle = Bundle.main.bundleIdentifier ?? ""
        let apps: [(pid: pid_t, bundle: String, isSystem: Bool)] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.processIdentifier != ownPID, let bundle = app.bundleIdentifier else { return nil }
            let path = app.bundleURL?.resolvingSymlinksInPath().path ?? ""
            if ["xpc", "appex"].contains(app.bundleURL?.pathExtension ?? "") { return nil }
            let isSystem = ["/System/", "/usr/", "/Library/Apple/"].contains(where: path.hasPrefix)
            return (app.processIdentifier, bundle, isSystem)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var keep = Array(repeating: false, count: apps.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: apps.count) { index in
                let app = apps[index]
                let result = app.isSystem || keepsVisible(pid: app.pid, rightOf: boundaryX)
                lock.lock()
                keep[index] = result
                lock.unlock()
            }
            var allowed = Set<String>([ownBundle])
            for (index, app) in apps.enumerated() where keep[index] { allowed.insert(app.bundle) }
            let list = Array(allowed).sorted()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(list) }
            }
        }
    }

    /// true khi app có icon bên phải ranh giới, hoặc không trả lời được (giữ lại cho an toàn).
    /// false khi app không có icon nào, hoặc mọi icon đều nằm bên trái.
    private static func keepsVisible(pid: pid_t, rightOf boundaryX: CGFloat) -> Bool {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var barValue: CFTypeRef?
        let barError = AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &barValue)
        if barError == .cannotComplete { return true }
        guard barError == .success, let barValue, CFGetTypeID(barValue) == AXUIElementGetTypeID() else { return false }
        var childrenValue: CFTypeRef?
        let childrenError = AXUIElementCopyAttributeValue(barValue as! AXUIElement, kAXChildrenAttribute as CFString, &childrenValue)
        if childrenError == .cannotComplete { return true }
        guard childrenError == .success, let children = childrenValue as? [AXUIElement], !children.isEmpty else { return false }
        for child in children {
            var positionValue: CFTypeRef?
            var sizeValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &positionValue) == .success,
                  AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeValue) == .success,
                  let positionValue, let sizeValue,
                  CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID() else {
                return true
            }
            var position = CGPoint.zero
            var size = CGSize.zero
            AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
            AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
            if position.x + size.width / 2 > boundaryX { return true }
        }
        return false
    }
}
