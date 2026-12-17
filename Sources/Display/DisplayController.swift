// Super Notch — Bộ điều khiển hợp nhất Giai đoạn 4 (DisplayServices, DDC/CI, Extra Dim, Warm Tint, Night Shift, True Tone, HiDPI/Hz, Rotation, Mirror, Key Sync).

import AppKit
import CoreGraphics
import Foundation
import ObjectiveC
import os
import QuartzCore

// MARK: - Cửa sổ phủ Giảm sáng sâu (Extra Dim) & Màu ấm (Warm Tint)

private final class DisplayOverlayCanvasView: NSView {
    private let dimLayer = CALayer()
    private let tintLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        dimLayer.backgroundColor = NSColor.clear.cgColor
        tintLayer.backgroundColor = NSColor.clear.cgColor
        tintLayer.compositingFilter = "multiplyBlendMode"
        layer?.addSublayer(dimLayer)
        layer?.addSublayer(tintLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.frame = bounds
        tintLayer.frame = bounds
        CATransaction.commit()
    }

    func update(dimAlpha: CGFloat, tintColor: NSColor?, tintStrength: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.backgroundColor = dimAlpha > 0.002
            ? NSColor.black.withAlphaComponent(min(0.88, max(0, dimAlpha))).cgColor
            : NSColor.clear.cgColor

        if let tintColor, tintStrength > 0.01 {
            // Pha trộn mượt từ trắng -> màu tint để vừa giữ độ tương phản chữ vừa lọc ánh sáng xanh.
            let c = tintColor.usingColorSpace(.sRGB) ?? tintColor
            let s = min(1.0, max(0.0, tintStrength)) * 0.72
            let r = 1.0 - (1.0 - c.redComponent) * s
            let g = 1.0 - (1.0 - c.greenComponent) * s
            let b = 1.0 - (1.0 - c.blueComponent) * s
            tintLayer.backgroundColor = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0).cgColor
        } else {
            tintLayer.backgroundColor = NSColor.clear.cgColor
        }
        CATransaction.commit()
    }
}

@MainActor
private final class DisplayOverlayController {
    private var panels: [CGDirectDisplayID: (panel: NSPanel, canvas: DisplayOverlayCanvasView)] = [:]

    func apply(displayID: CGDirectDisplayID, screenFrame: NSRect, dimAlpha: CGFloat, tintPreset: DisplayTintPreset, tintStrength: CGFloat) {
        let needsOverlay = dimAlpha > 0.004 || (tintPreset != .none && tintStrength > 0.01)
        guard needsOverlay else {
            remove(displayID: displayID)
            return
        }

        let entry: (panel: NSPanel, canvas: DisplayOverlayCanvasView)
        if let existing = panels[displayID] {
            entry = existing
            if entry.panel.frame != screenFrame {
                entry.panel.setFrame(screenFrame, display: false)
            }
        } else {
            let p = NSPanel(
                contentRect: screenFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            // Nằm trên cửa sổ thường, Dock & Menu Bar (+1), nhưng DƯỚI Tai thỏ (+3) để luôn chỉnh sáng lại được.
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            p.ignoresMouseEvents = true
            p.sharingType = .none
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let canvas = DisplayOverlayCanvasView(frame: NSRect(origin: .zero, size: screenFrame.size))
            p.contentView = canvas
            p.orderFrontRegardless()
            entry = (p, canvas)
            panels[displayID] = entry
        }

        entry.canvas.update(dimAlpha: dimAlpha, tintColor: tintPreset.tintColor, tintStrength: tintStrength)
    }

    func remove(displayID: CGDirectDisplayID) {
        guard let existing = panels.removeValue(forKey: displayID) else { return }
        existing.panel.orderOut(nil)
        existing.panel.close()
    }

    func retainOnly(displayIDs: Set<CGDirectDisplayID>) {
        for did in panels.keys where !displayIDs.contains(did) {
            remove(displayID: did)
        }
    }

    func removeAll() {
        for did in Array(panels.keys) {
            remove(displayID: did)
        }
    }

    var count: Int { panels.count }
}

// MARK: - CoreBrightness & MonitorPanel Runtime Bridges

private final class CoreBrightnessBridge {
    private let cbHandle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
    private let blueLightClient: AnyObject?
    private let trueToneClient: AnyObject?

    init() {
        _ = cbHandle
        if let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type {
            blueLightClient = cls.init()
        } else {
            blueLightClient = nil
        }
        if let cls = NSClassFromString("CBTrueToneClient") as? NSObject.Type {
            trueToneClient = cls.init()
        } else {
            trueToneClient = nil
        }
    }

    var nightShiftSupported: Bool {
        guard let c = blueLightClient, let cls = object_getClass(c) else { return false }
        let sel = NSSelectorFromString("supported")
        guard class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return false }
        return unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(c, sel)
    }

    func readNightShift() -> (enabled: Bool, strength: Double) {
        guard let c = blueLightClient, let cls = object_getClass(c) else { return (false, 0.5) }
        var buf = [UInt8](repeating: 0, count: 64)
        let stSel = NSSelectorFromString("getBlueLightStatus:")
        var enabled = false
        if class_respondsToSelector(cls, stSel),
           let imp = class_getMethodImplementation(cls, stSel) {
            let fn = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool).self)
            let ok = buf.withUnsafeMutableBytes { ptr in
                guard let base = ptr.baseAddress else { return false }
                return fn(c, stSel, base)
            }
            if ok {
                enabled = (buf[1] != 0)
            }
        }
        var strength: Float = 0.5
        let strSel = NSSelectorFromString("getStrength:")
        if class_respondsToSelector(cls, strSel),
           let imp = class_getMethodImplementation(cls, strSel) {
            let fn = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> Bool).self)
            _ = fn(c, strSel, &strength)
        }
        return (enabled, Double(min(max(strength, 0), 1)))
    }

    func setNightShift(enabled: Bool) {
        guard let c = blueLightClient, let cls = object_getClass(c) else { return }
        let sel = NSSelectorFromString("setEnabled:")
        guard class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return }
        _ = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Bool) -> Bool).self)(c, sel, enabled)
    }

    func setNightShiftStrength(_ value: Double) {
        guard let c = blueLightClient, let cls = object_getClass(c) else { return }
        let sel = NSSelectorFromString("setStrength:commit:")
        guard class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return }
        _ = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Float, Bool) -> Bool).self)(c, sel, Float(min(max(value, 0), 1)), true)
    }

    var trueToneSupported: Bool {
        guard let c = trueToneClient, let cls = object_getClass(c) else { return false }
        let supSel = NSSelectorFromString("supported")
        let availSel = NSSelectorFromString("available")
        guard class_respondsToSelector(cls, supSel),
              class_respondsToSelector(cls, availSel),
              let supImp = class_getMethodImplementation(cls, supSel),
              let availImp = class_getMethodImplementation(cls, availSel) else { return false }
        let sup = unsafeBitCast(supImp, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(c, supSel)
        let avail = unsafeBitCast(availImp, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(c, availSel)
        return sup && avail
    }

    func readTrueToneEnabled() -> Bool {
        guard let c = trueToneClient, let cls = object_getClass(c) else { return false }
        let sel = NSSelectorFromString("enabled")
        guard class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return false }
        return unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(c, sel)
    }

    func setTrueTone(enabled: Bool) {
        guard let c = trueToneClient, let cls = object_getClass(c) else { return }
        let sel = NSSelectorFromString("setEnabled:")
        guard class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return }
        _ = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Bool) -> Bool).self)(c, sel, enabled)
    }
}

private final class MonitorPanelBridge {
    private let mpHandle = dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY)
    private let mgr: AnyObject?

    init() {
        _ = mpHandle
        if let cls = NSClassFromString("MPDisplayMgr") as? NSObject.Type {
            mgr = cls.init()
        } else {
            mgr = nil
        }
    }

    private func mpDisplay(for displayID: CGDirectDisplayID) -> AnyObject? {
        guard let mgr, let cls = object_getClass(mgr) else { return nil }
        let sel = NSSelectorFromString("displayWithID:")
        guard class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return nil }
        return unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Int32) -> AnyObject?).self)(mgr, sel, Int32(bitPattern: displayID))
    }

    func orientationInfo(for displayID: CGDirectDisplayID) -> (angle: Int, canRotate: Bool) {
        let cgAngle = Int(CGDisplayRotation(displayID).rounded())
        guard let disp = mpDisplay(for: displayID), let cls = object_getClass(disp) else {
            return (cgAngle, false)
        }
        var angle = cgAngle
        let oSel = NSSelectorFromString("orientation")
        if class_respondsToSelector(cls, oSel),
           let imp = class_getMethodImplementation(cls, oSel) {
            angle = Int(unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector) -> Int32).self)(disp, oSel))
        }
        var canRotate = false
        let cSel = NSSelectorFromString("canChangeOrientation")
        if class_respondsToSelector(cls, cSel),
           let imp = class_getMethodImplementation(cls, cSel) {
            canRotate = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector) -> Bool).self)(disp, cSel)
        }
        return (angle, canRotate)
    }

    func setOrientation(_ angle: Int, for displayID: CGDirectDisplayID) -> Bool {
        let normalized = ((angle % 360) + 360) % 360
        guard let disp = mpDisplay(for: displayID), let cls = object_getClass(disp) else { return false }
        let sel = NSSelectorFromString("setOrientation:")
        guard class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return false }
        unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Int32) -> Void).self)(disp, sel, Int32(normalized))
        return true
    }
}

// MARK: - Theo dõi phím sáng bàn phím cho màn hình rời dưới con trỏ

private let brightnessTapConfigLock = OSAllocatedUnfairLock(initialState: false)
private let brightnessTapPortLock = OSAllocatedUnfairLock<CFMachPort?>(initialState: nil)

private func brightnessKeyEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let port = brightnessTapPortLock.withLock({ $0 }),
           brightnessTapConfigLock.withLock({ $0 }) {
            CGEvent.tapEnable(tap: port, enable: true)
        }
        return Unmanaged.passUnretained(event)
    }
    guard type.rawValue == 14,
          brightnessTapConfigLock.withLock({ $0 }) else {
        return Unmanaged.passUnretained(event)
    }

    let loc = event.location
    var targetID: CGDirectDisplayID = 0
    var count: UInt32 = 0
    CGGetDisplaysWithPoint(loc, 1, &targetID, &count)
    guard count > 0, targetID != 0, CGDisplayIsBuiltin(targetID) == 0 else {
        return Unmanaged.passUnretained(event)
    }

    var isKeyUp = false
    var isBrightnessKey = false
    var isUpKey = false

    // NSEvent(cgEvent:) cho NX_SYSDEFINED là an toàn để đọc payload phím phần cứng trên AppKit 14+.
    if let nsEvent = NSEvent(cgEvent: event),
       nsEvent.type == .systemDefined,
       nsEvent.subtype.rawValue == 8 {
        let data1 = nsEvent.data1
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let keyFlags = data1 & 0x0000_FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        if keyCode == 2 || keyCode == 3 { // 2 = NX_KEYTYPE_BRIGHTNESS_UP, 3 = NX_KEYTYPE_BRIGHTNESS_DOWN
            isBrightnessKey = true
            isUpKey = (keyCode == 2)
            isKeyUp = (keyState == 0x0B)
        }
    }

    guard isBrightnessKey else {
        return Unmanaged.passUnretained(event)
    }
    if !isKeyUp {
        let capturedID = targetID
        let stepUp = isUpKey
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DisplayManager.shared.stepBrightnessFromKey(displayID: capturedID, up: stepUp)
            }
        }
    }
    // Chặn sự kiện để macOS không chỉnh nhầm màn hình phụ không mong muốn khi đang chỉnh màn hình rời.
    return nil
}

// MARK: - DisplayManager hợp nhất

@MainActor
final class DisplayManager: ObservableObject {
    static let shared = DisplayManager()

    @Published var displays: [ManagedDisplay] = []
    @Published var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    @Published var nightShiftSupported = false
    @Published var nightShiftEnabled = false
    @Published var nightShiftStrength: Double = 0.5
    @Published var trueToneSupported = false
    @Published var trueToneEnabled = false
    @Published var statusMessage: String?

    private let overlayController = DisplayOverlayController()
    private let cbBridge = CoreBrightnessBridge()
    private let mpBridge = MonitorPanelBridge()

    private var rawModesByDisplay: [CGDirectDisplayID: [CGDisplayMode]] = [:]
    private var ddcSupported: [CGDirectDisplayID: Bool] = [:]
    private var ddcBrightness: [CGDirectDisplayID: Double] = [:]
    private var ddcBrightnessMax: [CGDirectDisplayID: UInt16] = [:]
    private var ddcContrast: [CGDirectDisplayID: Double] = [:]
    private var ddcContrastMax: [CGDirectDisplayID: UInt16] = [:]
    private var ddcVolume: [CGDirectDisplayID: Double] = [:]
    private var ddcVolumeMax: [CGDirectDisplayID: UInt16] = [:]
    private var softwareBrightness: [CGDirectDisplayID: Double] = [:]
    private var extraDimByDisplay: [CGDirectDisplayID: Double] = [:]
    private var tintPresetByDisplay: [CGDirectDisplayID: DisplayTintPreset] = [:]
    private var tintStrengthByDisplay: [CGDirectDisplayID: Double] = [:]

    private var screenObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var statusWork: DispatchWorkItem?
    private var keyTapPort: CFMachPort?
    private var keyTapSource: CFRunLoopSource?
    private var started = false

    private init() {}

    var selectedDisplay: ManagedDisplay? {
        displays.first(where: { $0.id == selectedDisplayID }) ?? displays.first
    }

    /// Đang chạy (đã `start()`, chưa `tearDown()`). Khối Màn hình tắt thì false.
    var isRunning: Bool { started }
    /// Số lớp phủ giảm sáng / màu ấm đang hiện (khối Màn hình tắt thì luôn 0).
    var overlayCount: Int { overlayController.count }

    /// Gọi lại khi đang chạy thì không làm gì. Khối Màn hình đang tắt thì không gắn gì cả.
    func start() {
        guard !started, FeatureCenter.shared.isEnabled(.display) else { return }
        started = true
        // Giới hạn làm mờ có thể đã bị hạ lúc khối tắt (`clampExtraDimToLimit` bỏ qua khi chưa chạy): ép lại ngay khi bật.
        // Chỉ ép giá trị, không đồng bộ: `refreshDisplays` bên dưới dựng lớp phủ và danh sách màn hình một lần.
        clampExtraDimValues()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshDisplays(probeDDC: true)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshDisplays(probeDDC: DisplaySettings.shared.enableDDC)
            }
        }
        refreshDisplays(probeDDC: true)
        updateBrightnessKeySync()
    }

    func tearDown() {
        stopKeyTap()
        statusWork?.cancel()
        statusWork = nil
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        overlayController.removeAll()
        DisplayPiPManager.shared.closeAll()
        VirtualDisplayManager.shared.destroyAll()
        started = false
    }

    func handleSettingsChanged() {
        // Khối Màn hình tắt: đổi cài đặt không dựng lại lớp phủ / không hỏi DDC.
        guard started else { return }
        if !DisplaySettings.shared.enableDDC {
            ddcSupported.removeAll()
        }
        refreshDisplays(probeDDC: DisplaySettings.shared.enableDDC)
        updateBrightnessKeySync()
    }

    func clampExtraDimToLimit() {
        guard started else { return }
        if clampExtraDimValues() {
            syncAllOverlays()
            rebuildDisplayModelsOnly()
        }
    }

    /// Hạ các mức làm mờ vượt giới hạn, không đồng bộ lớp phủ. Trả về true nếu có giá trị đổi.
    @discardableResult
    private func clampExtraDimValues() -> Bool {
        let cap = DisplaySettings.shared.maxExtraDim
        var changed = false
        for (did, val) in extraDimByDisplay where val > cap {
            extraDimByDisplay[did] = cap
            changed = true
        }
        return changed
    }

    func updateBrightnessKeySync() {
        // Khối Màn hình tắt (chưa `start()` / đã `tearDown()`): không gắn lại tap phím độ sáng.
        let wantActive = started && DisplaySettings.shared.syncBrightnessKeysToExternal && PermissionCenter.shared.accessibilityTrusted
        brightnessTapConfigLock.withLock { $0 = wantActive }
        if wantActive {
            if keyTapPort == nil { installKeyTap() }
            if let port = keyTapPort { CGEvent.tapEnable(tap: port, enable: true) }
        } else {
            stopKeyTap()
        }
    }

    private func installKeyTap() {
        let mask = CGEventMask(1) << 14 // NX_SYSDEFINED
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: brightnessKeyEventTapCallback,
            userInfo: nil
        ) else {
            return
        }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        brightnessTapPortLock.withLock { $0 = port }
        keyTapPort = port
        keyTapSource = src
    }

    private func stopKeyTap() {
        brightnessTapConfigLock.withLock { $0 = false }
        brightnessTapPortLock.withLock { $0 = nil }
        if let src = keyTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            keyTapSource = nil
        }
        if let port = keyTapPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            keyTapPort = nil
        }
    }

    private func pruneDisconnectedDisplayState(keeping activeIDs: Set<CGDirectDisplayID>) {
        guard !activeIDs.isEmpty else { return }
        ddcSupported = ddcSupported.filter { activeIDs.contains($0.key) }
        ddcBrightness = ddcBrightness.filter { activeIDs.contains($0.key) }
        ddcBrightnessMax = ddcBrightnessMax.filter { activeIDs.contains($0.key) }
        ddcContrast = ddcContrast.filter { activeIDs.contains($0.key) }
        ddcContrastMax = ddcContrastMax.filter { activeIDs.contains($0.key) }
        ddcVolume = ddcVolume.filter { activeIDs.contains($0.key) }
        ddcVolumeMax = ddcVolumeMax.filter { activeIDs.contains($0.key) }
        softwareBrightness = softwareBrightness.filter { activeIDs.contains($0.key) }
        extraDimByDisplay = extraDimByDisplay.filter { activeIDs.contains($0.key) }
        tintPresetByDisplay = tintPresetByDisplay.filter { activeIDs.contains($0.key) }
        tintStrengthByDisplay = tintStrengthByDisplay.filter { activeIDs.contains($0.key) }
    }

    func refreshDisplays(probeDDC: Bool = false) {
        nightShiftSupported = cbBridge.nightShiftSupported
        if nightShiftSupported {
            let st = cbBridge.readNightShift()
            nightShiftEnabled = st.enabled
            nightShiftStrength = st.strength
        }
        trueToneSupported = cbBridge.trueToneSupported
        if trueToneSupported {
            trueToneEnabled = cbBridge.readTrueToneEnabled()
        }

        rebuildDisplayModelsOnly()

        let activeIDs = Set(displays.map(\.id))
        pruneDisconnectedDisplayState(keeping: activeIDs)
        DisplayPiPManager.shared.retainOnly(displayIDs: activeIDs)
        overlayController.retainOnly(displayIDs: activeIDs)
        syncAllOverlays()

        let externalPhysicalIDs = displays.filter { !$0.isBuiltin && !$0.isVirtual }.map(\.id)
        // Đã `tearDown()` (khối Màn hình tắt; vd lượt làm mới hẹn sau khi đổi chế độ / xoá màn ảo): không hỏi DDC.
        if started && probeDDC && DisplaySettings.shared.enableDDC && !externalPhysicalIDs.isEmpty {
            DDCController.shared.refreshServices(externalDisplayIDs: externalPhysicalIDs)
            for did in externalPhysicalIDs {
                DDCController.shared.probeDisplay(did, externalDisplayIDs: externalPhysicalIDs, rebuild: false) { [weak self] res in
                    Task { @MainActor in
                        self?.applyDDCProbe(res, for: did)
                    }
                }
            }
        }
    }

    /// Kết quả hỏi DDC về (bất đồng bộ). Về muộn sau `tearDown()` (khối Màn hình tắt) thì bỏ: không dựng lại lớp phủ.
    func applyDDCProbe(_ res: DDCProbeResult, for displayID: CGDirectDisplayID) {
        guard started else { return }
        ddcSupported[displayID] = res.supported
        if let b = res.brightness, b.max > 0 {
            ddcBrightnessMax[displayID] = b.max
            ddcBrightness[displayID] = Double(b.current) / Double(b.max)
        }
        if let c = res.contrast, c.max > 0 {
            ddcContrastMax[displayID] = c.max
            ddcContrast[displayID] = Double(c.current) / Double(c.max)
        }
        if let v = res.volume, v.max > 0 {
            ddcVolumeMax[displayID] = v.max
            ddcVolume[displayID] = Double(v.current) / Double(v.max)
        }
        rebuildDisplayModelsOnly()
        syncOverlay(for: displayID)
    }

    private func rebuildDisplayModelsOnly() {
        var newList: [ManagedDisplay] = []
        rawModesByDisplay.removeAll()

        let activeScreens = NSScreen.screens
        var unnamedExternalCount = 0
        for screen in activeScreens {
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let did = CGDirectDisplayID(num.uint32Value)
            let isBuiltin = CGDisplayIsBuiltin(did) != 0
            let isVirtual = VirtualDisplayManager.shared.isVirtual(did)
            let isMain = CGDisplayIsMain(did) != 0
            let mirrorMaster = CGDisplayMirrorsDisplay(did)
            let isMirrored = (mirrorMaster != kCGNullDirectDisplay && mirrorMaster != did)

            let currentMode = CGDisplayCopyDisplayMode(did)
            let logicalW = currentMode?.width ?? Int(screen.frame.width)
            let logicalH = currentMode?.height ?? Int(screen.frame.height)
            let pixelW = currentMode?.pixelWidth ?? Int(screen.frame.width * screen.backingScaleFactor)
            let currentHz = currentMode.map { Int($0.refreshRate.rounded()) } ?? 0
            let currentHiDPI = pixelW > logicalW

            let rotInfo: (angle: Int, canRotate: Bool) = isVirtual
                ? (VirtualDisplayManager.shared.virtualDisplays.first(where: { $0.displayID == did })?.rotation ?? 0, true)
                : mpBridge.orientationInfo(for: did)

            let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue!] as CFDictionary
            let rawModes = ((CGDisplayCopyAllDisplayModes(did, opts) as? [CGDisplayMode]) ?? [])
                .filter { $0.isUsableForDesktopGUI() }
            rawModesByDisplay[did] = rawModes

            let (modeOptions, currentRates) = buildModeOptions(
                rawModes: rawModes,
                currentLogicalW: logicalW,
                currentLogicalH: logicalH,
                currentHiDPI: currentHiDPI
            )

            let nativeBright = isVirtual ? nil : MacSystemIntegrationService.readMainDisplayBrightness(displayID: did)
            let hasDDC = !isBuiltin && !isVirtual && DisplaySettings.shared.enableDDC && (ddcSupported[did] == true)
            let method: DisplayBrightnessMethod
            let brightValue: Double
            if hasDDC {
                method = .ddc
                brightValue = ddcBrightness[did] ?? (nativeBright.map(Double.init) ?? 1.0)
            } else if let nb = nativeBright {
                method = .native
                brightValue = Double(nb)
            } else {
                method = .software
                brightValue = softwareBrightness[did] ?? 1.0
            }

            let managed = ManagedDisplay(
                id: did,
                name: Self.displayName(screen.localizedName, isBuiltin: isBuiltin, unnamedIndex: &unnamedExternalCount),
                isBuiltin: isBuiltin,
                isVirtual: isVirtual,
                isMain: isMain,
                isMirrored: isMirrored,
                mirrorMasterID: isMirrored ? mirrorMaster : nil,
                logicalWidth: logicalW,
                logicalHeight: logicalH,
                refreshHz: currentHz,
                isHiDPI: currentHiDPI,
                rotation: rotInfo.angle,
                canRotate: rotInfo.canRotate,
                brightnessMethod: method,
                supportsDDC: hasDDC,
                brightness: min(max(brightValue, 0), 1),
                contrast: ddcContrast[did] ?? 0.5,
                volume: ddcVolume[did] ?? 0.5,
                extraDim: extraDimByDisplay[did] ?? 0,
                tintPreset: tintPresetByDisplay[did] ?? .none,
                tintStrength: tintStrengthByDisplay[did] ?? 0.45,
                modes: modeOptions,
                currentRefreshRates: currentRates
            )
            newList.append(managed)
        }

        // Đặt Built-in hoặc Main lên đầu, tiếp theo là màn hình rời rồi màn hình ảo.
        newList.sort { lhs, rhs in
            if lhs.isBuiltin != rhs.isBuiltin { return lhs.isBuiltin }
            if lhs.isVirtual != rhs.isVirtual { return !lhs.isVirtual }
            if lhs.isMain != rhs.isMain { return lhs.isMain }
            return lhs.id < rhs.id
        }

        displays = newList
        if !newList.contains(where: { $0.id == selectedDisplayID }), let first = newList.first {
            selectedDisplayID = first.id
        }
    }

    /// Màn hình không khai tên trong EDID (hay gặp ở màn hình di động) khiến macOS trả tên rỗng: đặt tên dự phòng
    /// để menu chọn màn hình không chỉ còn mỗi độ phân giải.
    private static func displayName(_ raw: String, isBuiltin: Bool, unnamedIndex: inout Int) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if isBuiltin { return L("Màn hình tích hợp", "Built-in Display") }
        unnamedIndex += 1
        return unnamedIndex == 1 ? L("Màn hình rời", "External Display") : L("Màn hình rời \(unnamedIndex)", "External Display \(unnamedIndex)")
    }

    private func buildModeOptions(
        rawModes: [CGDisplayMode],
        currentLogicalW: Int,
        currentLogicalH: Int,
        currentHiDPI: Bool
    ) -> ([DisplayModeOption], [Int]) {
        struct Key: Hashable {
            let w: Int
            let h: Int
            let hi: Bool
        }
        var grouped: [Key: (pxW: Int, pxH: Int)] = [:]
        var currentRates = Set<Int>()

        for mode in rawModes {
            let w = mode.width
            let h = mode.height
            let hi = mode.pixelWidth > w
            let hz = Int(mode.refreshRate.rounded())
            if w == currentLogicalW && h == currentLogicalH && hi == currentHiDPI && hz > 0 {
                currentRates.insert(hz)
            }
            let key = Key(w: w, h: h, hi: hi)
            var cur = grouped[key] ?? (mode.pixelWidth, mode.pixelHeight)
            if mode.pixelWidth * mode.pixelHeight > cur.pxW * cur.pxH {
                cur.pxW = mode.pixelWidth
                cur.pxH = mode.pixelHeight
            }
            grouped[key] = cur
        }

        let options = grouped.map { key, val in
            DisplayModeOption(
                logicalWidth: key.w,
                logicalHeight: key.h,
                pixelWidth: val.pxW,
                pixelHeight: val.pxH,
                isHiDPI: key.hi,
                isCurrent: key.w == currentLogicalW && key.h == currentLogicalH && key.hi == currentHiDPI
            )
        }
        .sorted { a, b in
            if a.logicalWidth != b.logicalWidth { return a.logicalWidth > b.logicalWidth }
            if a.logicalHeight != b.logicalHeight { return a.logicalHeight > b.logicalHeight }
            return a.isHiDPI && !b.isHiDPI
        }

        return (options, currentRates.sorted(by: >))
    }

    // MARK: - Actions: Brightness, DDC, Extra Dim, Tint, Night Shift, True Tone

    func setBrightness(_ value: Double, for displayID: CGDirectDisplayID, showOSD: Bool = false) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }) else { return }
        let clamped = min(max(value, displays[idx].brightnessMethod == .native ? 0.05 : 0.0), 1.0)
        displays[idx].brightness = clamped

        switch displays[idx].brightnessMethod {
        case .native:
            MacSystemIntegrationService.setMainDisplayBrightness(Float(clamped), displayID: displayID)
        case .ddc:
            ddcBrightness[displayID] = clamped
            let maxVal = ddcBrightnessMax[displayID] ?? 100
            let target = UInt16((clamped * Double(maxVal)).rounded())
            DDCController.shared.setVCP(.brightness, value: target, for: displayID)
        case .software:
            softwareBrightness[displayID] = clamped
            syncOverlay(for: displayID)
        }

        if showOSD {
            AppDelegate.shared?.model.showTransient(
                .displayOSD(
                    symbol: "sun.max.fill",
                    title: displays[idx].name,
                    valueText: "\(Int((clamped * 100).rounded()))%",
                    fraction: clamped,
                    tintHex: "#FFFFFF"
                ),
                seconds: 1.8
            )
        }
    }

    func stepBrightnessFromKey(displayID: CGDirectDisplayID, up: Bool) {
        // Phím độ sáng còn trong hàng đợi lúc tap vừa bị gỡ (khối Màn hình tắt): bỏ.
        guard started else { return }
        if !displays.contains(where: { $0.id == displayID }) {
            refreshDisplays(probeDDC: true)
        }
        guard let d = displays.first(where: { $0.id == displayID }) else { return }
        let step = up ? 0.0625 : -0.0625
        setBrightness(d.brightness + step, for: displayID, showOSD: true)
    }

    func setContrast(_ value: Double, for displayID: CGDirectDisplayID) {
        let clamped = min(max(value, 0), 1)
        ddcContrast[displayID] = clamped
        if let idx = displays.firstIndex(where: { $0.id == displayID }) {
            displays[idx].contrast = clamped
        }
        let maxVal = ddcContrastMax[displayID] ?? 100
        DDCController.shared.setVCP(.contrast, value: UInt16((clamped * Double(maxVal)).rounded()), for: displayID)
    }

    func setVolume(_ value: Double, for displayID: CGDirectDisplayID) {
        let clamped = min(max(value, 0), 1)
        ddcVolume[displayID] = clamped
        if let idx = displays.firstIndex(where: { $0.id == displayID }) {
            displays[idx].volume = clamped
        }
        let maxVal = ddcVolumeMax[displayID] ?? 100
        DDCController.shared.setVCP(.audioVolume, value: UInt16((clamped * Double(maxVal)).rounded()), for: displayID)
    }

    func setInputSource(_ input: DDCInputSource, for displayID: CGDirectDisplayID) {
        DDCController.shared.setVCP(.inputSource, value: input.rawValue, for: displayID, immediate: true)
        flashStatus(L("Đã gửi lệnh chuyển ngõ vào \(input.title)", "Switched input to \(input.title)"))
    }

    func setExtraDim(_ value: Double, for displayID: CGDirectDisplayID) {
        let clamped = min(max(value, 0), DisplaySettings.shared.maxExtraDim)
        extraDimByDisplay[displayID] = clamped
        if let idx = displays.firstIndex(where: { $0.id == displayID }) {
            displays[idx].extraDim = clamped
        }
        syncOverlay(for: displayID)
    }

    func setTintPreset(_ preset: DisplayTintPreset, for displayID: CGDirectDisplayID) {
        tintPresetByDisplay[displayID] = preset
        if preset != .none && (tintStrengthByDisplay[displayID] ?? 0) < 0.1 {
            tintStrengthByDisplay[displayID] = 0.45
        }
        if let idx = displays.firstIndex(where: { $0.id == displayID }) {
            displays[idx].tintPreset = preset
            displays[idx].tintStrength = tintStrengthByDisplay[displayID] ?? 0.45
        }
        syncOverlay(for: displayID)
    }

    func setTintStrength(_ value: Double, for displayID: CGDirectDisplayID) {
        let clamped = min(max(value, 0.1), 1.0)
        tintStrengthByDisplay[displayID] = clamped
        if let idx = displays.firstIndex(where: { $0.id == displayID }) {
            displays[idx].tintStrength = clamped
        }
        syncOverlay(for: displayID)
    }

    func resetDimAndTint(for displayID: CGDirectDisplayID) {
        extraDimByDisplay[displayID] = 0
        tintPresetByDisplay[displayID] = DisplayTintPreset.none
        if softwareBrightness[displayID] != nil {
            softwareBrightness[displayID] = 1.0
        }
        if let idx = displays.firstIndex(where: { $0.id == displayID }) {
            displays[idx].extraDim = 0
            displays[idx].tintPreset = .none
            if displays[idx].brightnessMethod == .software {
                displays[idx].brightness = 1.0
            }
        }
        overlayController.remove(displayID: displayID)
    }

    func resetAllOverlays() {
        for did in displays.map(\.id) {
            resetDimAndTint(for: did)
        }
        overlayController.removeAll()
        flashStatus(L("Đã tắt toàn bộ Giảm sáng & Màu ấm", "Reset all Dim & Warm Tint overlays"))
    }

    func toggleNightShift() {
        guard nightShiftSupported else { return }
        let target = !nightShiftEnabled
        nightShiftEnabled = target
        cbBridge.setNightShift(enabled: target)
    }

    func setNightShiftStrength(_ val: Double) {
        let clamped = min(max(val, 0), 1)
        nightShiftStrength = clamped
        cbBridge.setNightShiftStrength(clamped)
    }

    func toggleTrueTone() {
        guard trueToneSupported else { return }
        let target = !trueToneEnabled
        trueToneEnabled = target
        cbBridge.setTrueTone(enabled: target)
    }

    private func syncAllOverlays() {
        for d in displays {
            syncOverlay(for: d.id)
        }
    }

    private func syncOverlay(for displayID: CGDirectDisplayID) {
        // Mọi đường dựng lớp phủ đều qua đây: khối Màn hình tắt (đã `tearDown()`) thì không dựng lại lớp phủ nào,
        // kể cả từ lượt làm mới / hỏi DDC / phím độ sáng về muộn.
        guard started else { return }
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }) else {
            overlayController.remove(displayID: displayID)
            return
        }
        let d = displays.first(where: { $0.id == displayID })
        let softDim = (d?.brightnessMethod == .software) ? max(0, 1.0 - (softwareBrightness[displayID] ?? 1.0)) : 0
        let extra = extraDimByDisplay[displayID] ?? 0
        let combinedDim = min(0.88, softDim + extra * (1.0 - softDim))
        let preset = tintPresetByDisplay[displayID] ?? .none
        let strength = tintStrengthByDisplay[displayID] ?? 0.45

        overlayController.apply(
            displayID: displayID,
            screenFrame: screen.frame,
            dimAlpha: combinedDim,
            tintPreset: preset,
            tintStrength: strength
        )
    }

    // MARK: - Actions: Resolution, Refresh Rate, Rotation, Mirroring, Virtual

    func applyResolution(option: DisplayModeOption, for displayID: CGDirectDisplayID) {
        guard let rawModes = rawModesByDisplay[displayID] else { return }
        let curHz = displays.first(where: { $0.id == displayID })?.refreshHz ?? 60
        let matches = rawModes.filter {
            $0.width == option.logicalWidth && $0.height == option.logicalHeight && ($0.pixelWidth > $0.width) == option.isHiDPI
        }
        guard let chosen = matches.first(where: { Int($0.refreshRate.rounded()) == curHz })
                ?? matches.max(by: { $0.refreshRate < $1.refreshRate }) else {
            flashStatus(L("Không tìm thấy chế độ hiển thị phù hợp", "Matching display mode unavailable"))
            return
        }
        applyCGMode(chosen, to: displayID)
    }

    func applyRefreshRate(_ hz: Int, for displayID: CGDirectDisplayID) {
        guard let rawModes = rawModesByDisplay[displayID],
              let cur = displays.first(where: { $0.id == displayID }) else { return }
        let matches = rawModes.filter {
            $0.width == cur.logicalWidth && $0.height == cur.logicalHeight && ($0.pixelWidth > $0.width) == cur.isHiDPI
        }
        guard let chosen = matches.first(where: { Int($0.refreshRate.rounded()) == hz }) else { return }
        applyCGMode(chosen, to: displayID)
    }

    private func applyCGMode(_ mode: CGDisplayMode, to displayID: CGDirectDisplayID) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        if CGConfigureDisplayWithDisplayMode(config, displayID, mode, nil) != .success {
            CGCancelDisplayConfiguration(config)
            flashStatus(L("macOS từ chối cấu hình chế độ màn hình", "macOS rejected display mode configuration"))
            return
        }
        let err = CGCompleteDisplayConfiguration(config, .permanently)
        if err == .success {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.refreshDisplays()
            }
        } else {
            flashStatus(L("macOS từ chối đổi chế độ màn hình (\(err.rawValue))", "macOS rejected mode change (\(err.rawValue))"))
        }
    }

    func setRotation(_ degrees: Int, for displayID: CGDirectDisplayID) {
        if VirtualDisplayManager.shared.isVirtual(displayID) {
            if VirtualDisplayManager.shared.setRotation(degrees, for: displayID) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    self?.refreshDisplays()
                }
            }
            return
        }
        if mpBridge.setOrientation(degrees, for: displayID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.refreshDisplays()
            }
        }
    }

    func setMirroring(displayID: CGDirectDisplayID, masterID: CGDirectDisplayID?) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        if CGConfigureDisplayMirrorOfDisplay(config, displayID, masterID ?? kCGNullDirectDisplay) != .success {
            CGCancelDisplayConfiguration(config)
            flashStatus(L("Không thay đổi được chế độ phản chiếu", "Couldn't change display mirroring"))
            return
        }
        let err = CGCompleteDisplayConfiguration(config, .permanently)
        if err == .success {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.refreshDisplays()
            }
        } else {
            flashStatus(L("Không thay đổi được chế độ phản chiếu", "Couldn't change display mirroring"))
        }
    }

    @discardableResult
    func createVirtualDisplay(preset: VirtualDisplayPreset) -> ActiveVirtualDisplay? {
        guard let created = VirtualDisplayManager.shared.create(preset: preset) else {
            flashStatus(L("Không tạo được màn hình ảo trên hệ thống này", "Virtual displays are not supported on this Mac"))
            return nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.refreshDisplays()
            self.selectedDisplayID = created.displayID
        }
        return created
    }

    func destroyVirtualDisplay(displayID: CGDirectDisplayID) {
        DisplayPiPManager.shared.closePiP(for: displayID)
        VirtualDisplayManager.shared.destroy(displayID: displayID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.refreshDisplays()
        }
    }

    private func flashStatus(_ text: String) {
        statusMessage = text
        statusWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.statusMessage = nil }
        }
        statusWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: w)
    }
}
