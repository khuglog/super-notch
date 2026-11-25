// Super Notch — Tách cửa sổ tai thỏ sang không gian phủ riêng của SkyLight (không gắn vào Desktop/Fullscreen Space)
// để vuốt chuyển Space 3 ngón không bao giờ kéo tai thỏ trượt ngang theo màn hình kể cả khi đang phát nhạc.

import AppKit
import Darwin

@MainActor
final class SkyLightNotchSpace {
    private typealias SLSMainConnectionIDFn = @convention(c) () -> Int32
    private typealias SLSSpaceCreateFn = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SLSSpaceDestroyFn = @convention(c) (Int32, UInt64) -> Void
    private typealias SLSSpaceSetAbsoluteLevelFn = @convention(c) (Int32, UInt64, Int32) -> Void
    private typealias SLSShowSpacesFn = @convention(c) (Int32, CFArray) -> Void
    private typealias SLSHideSpacesFn = @convention(c) (Int32, CFArray) -> Void
    private typealias SLSSpaceAddWindowsAndRemoveFn = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias SLSCopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private let cid: Int32
    private var sid: UInt64

    private let spaceDestroy: SLSSpaceDestroyFn
    private let showSpaces: SLSShowSpacesFn
    private let hideSpaces: SLSHideSpacesFn
    private let addWindowsAndRemove: SLSSpaceAddWindowsAndRemoveFn
    private let copySpacesForWindows: SLSCopySpacesForWindowsFn

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let symMainConn = dlsym(h, "SLSMainConnectionID"),
              let symCreate = dlsym(h, "SLSSpaceCreate"),
              let symDestroy = dlsym(h, "SLSSpaceDestroy"),
              let symSetLevel = dlsym(h, "SLSSpaceSetAbsoluteLevel"),
              let symShow = dlsym(h, "SLSShowSpaces"),
              let symHide = dlsym(h, "SLSHideSpaces"),
              let symAddRem = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces"),
              let symCopyWinSpaces = dlsym(h, "SLSCopySpacesForWindows") else {
            return nil
        }

        let mainConn = unsafeBitCast(symMainConn, to: SLSMainConnectionIDFn.self)
        let spaceCreate = unsafeBitCast(symCreate, to: SLSSpaceCreateFn.self)
        let spaceSetLevel = unsafeBitCast(symSetLevel, to: SLSSpaceSetAbsoluteLevelFn.self)

        let connID = mainConn()
        guard connID != 0 else { return nil }
        let createdSID = spaceCreate(connID, 1, nil)
        guard createdSID != 0 else { return nil }

        // Mức tuyệt đối 0 giữ nguyên thứ tự z-order của NSWindow.Level (menu bar < tai thỏ < popup NSMenu).
        spaceSetLevel(connID, createdSID, 0)

        self.cid = connID
        self.sid = createdSID
        self.spaceDestroy = unsafeBitCast(symDestroy, to: SLSSpaceDestroyFn.self)
        self.showSpaces = unsafeBitCast(symShow, to: SLSShowSpacesFn.self)
        self.hideSpaces = unsafeBitCast(symHide, to: SLSHideSpacesFn.self)
        self.addWindowsAndRemove = unsafeBitCast(symAddRem, to: SLSSpaceAddWindowsAndRemoveFn.self)
        self.copySpacesForWindows = unsafeBitCast(symCopyWinSpaces, to: SLSCopySpacesForWindowsFn.self)

        self.showSpaces(connID, [NSNumber(value: createdSID)] as CFArray)
    }

    func ensureShown() {
        guard sid != 0 else { return }
        showSpaces(cid, [NSNumber(value: sid)] as CFArray)
    }

    func pin(_ window: NSWindow) {
        guard sid != 0, window.windowNumber > 0 else { return }
        let widNum = NSNumber(value: window.windowNumber)
        let winList = [widNum] as CFArray
        if let existing = copySpacesForWindows(cid, 0xFF, winList)?.takeRetainedValue() as? [NSNumber],
           existing.count == 1,
           existing[0].uint64Value == sid {
            return
        }
        showSpaces(cid, [NSNumber(value: sid)] as CFArray)
        addWindowsAndRemove(cid, sid, winList, 7)
    }

    func tearDown() {
        guard sid != 0 else { return }
        let spaceList = [NSNumber(value: sid)] as CFArray
        hideSpaces(cid, spaceList)
        spaceDestroy(cid, sid)
        sid = 0
    }
}
