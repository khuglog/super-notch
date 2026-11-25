// Super Notch — Quản lý màn hình ảo gốc macOS qua CGVirtualDisplay runtime bridge.

import CoreGraphics
import Foundation
import ObjectiveC

struct ActiveVirtualDisplay: Identifiable {
    let id: UUID
    let displayID: CGDirectDisplayID
    let name: String
    let preset: VirtualDisplayPreset
    var rotation: Int
}

@MainActor
final class VirtualDisplayManager: ObservableObject {
    static let shared = VirtualDisplayManager()

    @Published private(set) var virtualDisplays: [ActiveVirtualDisplay] = []

    private struct RetainedEntry {
        var info: ActiveVirtualDisplay
        let instance: AnyObject
        let modes: [AnyObject]
        let queue: DispatchQueue
        var settings: AnyObject
    }

    private var entries: [UUID: RetainedEntry] = [:]
    private var nextSerial: UInt32 = 1

    private init() {}

    var isSupported: Bool {
        NSClassFromString("CGVirtualDisplay") != nil
            && NSClassFromString("CGVirtualDisplayDescriptor") != nil
            && NSClassFromString("CGVirtualDisplayMode") != nil
            && NSClassFromString("CGVirtualDisplaySettings") != nil
    }

    func isVirtual(_ displayID: CGDirectDisplayID) -> Bool {
        entries.values.contains { $0.info.displayID == displayID }
    }

    @discardableResult
    func create(preset: VirtualDisplayPreset) -> ActiveVirtualDisplay? {
        guard let descCls = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let modeCls = NSClassFromString("CGVirtualDisplayMode"),
              let settingsCls = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let dispCls = NSClassFromString("CGVirtualDisplay") else {
            return nil
        }

        let serial = nextSerial
        nextSerial += 1
        let displayName = "Super Notch \(preset.shortTitle) #\(serial)"
        let queue = DispatchQueue(label: "com.hungnguyen719.supernotch.vdisp.\(serial)")

        let descriptor = descCls.init()
        setObj(descriptor, "setName:", displayName as NSString)
        setUInt32(descriptor, "setMaxPixelsWide:", preset.maxPixelSize.width)
        setUInt32(descriptor, "setMaxPixelsHigh:", preset.maxPixelSize.height)
        setSize(descriptor, "setSizeInMillimeters:", preset.physicalSizeMm)
        setUInt32(descriptor, "setVendorID:", 0x1E6D)
        setUInt32(descriptor, "setProductID:", 0x5000 + serial)
        setUInt32(descriptor, "setSerialNum:", serial)
        setPoint(descriptor, "setRedPrimary:", CGPoint(x: 0.64, y: 0.33))
        setPoint(descriptor, "setGreenPrimary:", CGPoint(x: 0.30, y: 0.60))
        setPoint(descriptor, "setBluePrimary:", CGPoint(x: 0.15, y: 0.06))
        setPoint(descriptor, "setWhitePoint:", CGPoint(x: 0.3127, y: 0.3290))
        setObj(descriptor, "setDispatchQueue:", queue)

        var modeObjects: [AnyObject] = []
        for item in preset.pixelModes {
            if let mode = makeMode(modeCls: modeCls, width: item.width, height: item.height, refreshRate: item.hz) {
                modeObjects.append(mode)
            }
        }
        guard !modeObjects.isEmpty else { return nil }

        let settings = settingsCls.init()
        setUInt32(settings, "setHiDPI:", preset.isHiDPI ? 1 : 0)
        setObj(settings, "setModes:", modeObjects as NSArray)
        setUInt32(settings, "setRotation:", 0)

        guard let displayInstance = makeDisplay(dispCls: dispCls, descriptor: descriptor) else {
            return nil
        }
        guard applySettings(displayInstance, settings: settings) else {
            return nil
        }
        let did = readUInt32(displayInstance, "displayID")
        guard did != 0 else { return nil }

        let info = ActiveVirtualDisplay(
            id: UUID(),
            displayID: did,
            name: displayName,
            preset: preset,
            rotation: 0
        )
        entries[info.id] = RetainedEntry(
            info: info,
            instance: displayInstance,
            modes: modeObjects,
            queue: queue,
            settings: settings
        )
        syncPublishedList()
        return info
    }

    func setRotation(_ degrees: Int, for displayID: CGDirectDisplayID) -> Bool {
        let normalized = ((degrees % 360) + 360) % 360
        guard [0, 90, 180, 270].contains(normalized),
              let key = entries.first(where: { $0.value.info.displayID == displayID })?.key,
              var entry = entries[key] else {
            return false
        }
        setUInt32(entry.settings, "setRotation:", UInt32(normalized))
        guard applySettings(entry.instance, settings: entry.settings) else {
            return false
        }
        entry.info.rotation = normalized
        entries[key] = entry
        syncPublishedList()
        return true
    }

    func destroy(id: UUID) {
        entries.removeValue(forKey: id)
        syncPublishedList()
    }

    func destroy(displayID: CGDirectDisplayID) {
        if let key = entries.first(where: { $0.value.info.displayID == displayID })?.key {
            destroy(id: key)
        }
    }

    func destroyAll() {
        entries.removeAll()
        syncPublishedList()
    }

    private func syncPublishedList() {
        virtualDisplays = entries.values
            .map(\.info)
            .sorted { $0.displayID < $1.displayID }
    }

    // MARK: - Objective-C Runtime Helpers

    private func allocObject(_ cls: AnyClass) -> UnsafeMutableRawPointer? {
        guard let metaCls = object_getClass(cls) else { return nil }
        let allocSel = NSSelectorFromString("alloc")
        guard class_respondsToSelector(metaCls, allocSel),
              let imp = class_getMethodImplementation(metaCls, allocSel) else { return nil }
        typealias AllocFn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let fn = unsafeBitCast(imp, to: AllocFn.self)
        return fn(cls, allocSel)?.toOpaque()
    }

    private func makeMode(modeCls: AnyClass, width: UInt32, height: UInt32, refreshRate: Double) -> AnyObject? {
        let sel = NSSelectorFromString("initWithWidth:height:refreshRate:")
        guard class_respondsToSelector(modeCls, sel),
              let imp = class_getMethodImplementation(modeCls, sel),
              let raw = allocObject(modeCls) else { return nil }
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>?
        let fn = unsafeBitCast(imp, to: InitFn.self)
        return fn(raw, sel, width, height, refreshRate)?.takeRetainedValue()
    }

    private func makeDisplay(dispCls: AnyClass, descriptor: AnyObject) -> AnyObject? {
        let sel = NSSelectorFromString("initWithDescriptor:")
        guard class_respondsToSelector(dispCls, sel),
              let imp = class_getMethodImplementation(dispCls, sel),
              let raw = allocObject(dispCls) else { return nil }
        typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Selector, AnyObject) -> Unmanaged<AnyObject>?
        let fn = unsafeBitCast(imp, to: InitFn.self)
        return fn(raw, sel, descriptor)?.takeRetainedValue()
    }

    private func applySettings(_ display: AnyObject, settings: AnyObject) -> Bool {
        let sel = NSSelectorFromString("applySettings:")
        guard let cls = object_getClass(display),
              class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        let fn = unsafeBitCast(imp, to: Fn.self)
        return fn(display, sel, settings)
    }

    private func setObj(_ target: AnyObject, _ selName: String, _ value: AnyObject) {
        let sel = NSSelectorFromString(selName)
        guard let cls = object_getClass(target),
              class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(imp, to: Fn.self)(target, sel, value)
    }

    private func setUInt32(_ target: AnyObject, _ selName: String, _ value: UInt32) {
        let sel = NSSelectorFromString(selName)
        guard let cls = object_getClass(target),
              class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt32) -> Void
        unsafeBitCast(imp, to: Fn.self)(target, sel, value)
    }

    private func setSize(_ target: AnyObject, _ selName: String, _ value: CGSize) {
        let sel = NSSelectorFromString(selName)
        guard let cls = object_getClass(target),
              class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, CGSize) -> Void
        unsafeBitCast(imp, to: Fn.self)(target, sel, value)
    }

    private func setPoint(_ target: AnyObject, _ selName: String, _ value: CGPoint) {
        let sel = NSSelectorFromString(selName)
        guard let cls = object_getClass(target),
              class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, CGPoint) -> Void
        unsafeBitCast(imp, to: Fn.self)(target, sel, value)
    }

    private func readUInt32(_ target: AnyObject, _ selName: String) -> UInt32 {
        let sel = NSSelectorFromString(selName)
        guard let cls = object_getClass(target),
              class_respondsToSelector(cls, sel),
              let imp = class_getMethodImplementation(cls, sel) else { return 0 }
        typealias Fn = @convention(c) (AnyObject, Selector) -> UInt32
        return unsafeBitCast(imp, to: Fn.self)(target, sel)
    }
}
