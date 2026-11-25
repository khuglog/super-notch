// Super Notch — Điều khiển phần cứng màn hình rời qua DDC/CI I2C (Apple Silicon IOAVService + Intel IOFB/IOI2C).

import CoreGraphics
import Darwin
import Foundation
import IOKit
#if arch(x86_64)
import IOKit.i2c
#endif

enum DDCVCP: UInt8 {
    case brightness = 0x10
    case contrast = 0x12
    case inputSource = 0x60
    case audioVolume = 0x62
}

struct DDCProbeResult: Sendable {
    let supported: Bool
    let brightness: (current: UInt16, max: UInt16)?
    let contrast: (current: UInt16, max: UInt16)?
    let volume: (current: UInt16, max: UInt16)?
}

/// Giao tiếp DDC/CI an toàn đa luồng trên hàng đợi nối tiếp riêng, có gộp lệnh kéo thanh trượt (debounce).
final class DDCController: @unchecked Sendable {
    static let shared = DDCController()

    private let queue = DispatchQueue(label: "com.hungnguyen719.supernotch.ddc", qos: .userInitiated)
    private let iokitHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)

    #if arch(arm64)
    private var servicesByDisplay: [CGDirectDisplayID: AnyObject] = [:]
    private typealias IOAVServiceCreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias IOAVServiceReadI2CFn = @convention(c) (AnyObject?, UInt32, UInt32, UnsafeMutablePointer<UInt8>?, UInt32) -> IOReturn
    private typealias IOAVServiceWriteI2CFn = @convention(c) (AnyObject?, UInt32, UInt32, UnsafeMutablePointer<UInt8>?, UInt32) -> IOReturn
    private var createWithServiceFn: IOAVServiceCreateWithServiceFn?
    private var readI2CFn: IOAVServiceReadI2CFn?
    private var writeI2CFn: IOAVServiceWriteI2CFn?
    #else
    private let cgHandle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
    private typealias CGDisplayIOServicePortFn = @convention(c) (CGDirectDisplayID) -> io_service_t
    private typealias IOFBGetI2CInterfaceCountFn = @convention(c) (io_service_t, UnsafeMutablePointer<IOItemCount>) -> IOReturn
    private typealias IOFBCopyI2CInterfaceForBusFn = @convention(c) (io_service_t, IOOptionBits, UnsafeMutablePointer<io_service_t>) -> IOReturn
    private typealias IOI2CInterfaceOpenFn = @convention(c) (io_service_t, IOOptionBits, UnsafeMutablePointer<IOI2CConnectRef?>) -> IOReturn
    private typealias IOI2CSendRequestFn = @convention(c) (IOI2CConnectRef, IOOptionBits, UnsafeMutablePointer<IOI2CRequest>) -> IOReturn
    private typealias IOI2CInterfaceCloseFn = @convention(c) (IOI2CConnectRef, IOOptionBits) -> IOReturn
    private var displayPortFn: CGDisplayIOServicePortFn?
    private var getBusCountFn: IOFBGetI2CInterfaceCountFn?
    private var copyBusFn: IOFBCopyI2CInterfaceForBusFn?
    private var i2cOpenFn: IOI2CInterfaceOpenFn?
    private var i2cSendFn: IOI2CSendRequestFn?
    private var i2cCloseFn: IOI2CInterfaceCloseFn?
    #endif

    private struct PendingWrite {
        let displayID: CGDirectDisplayID
        let vcp: UInt8
        let value: UInt16
    }

    private struct WriteKey: Hashable {
        let displayID: CGDirectDisplayID
        let vcp: UInt8
    }

    private var pendingWrites: [WriteKey: PendingWrite] = [:]
    private var scheduledFlushKeys: Set<WriteKey> = []
    private var lastWriteTime: [WriteKey: UInt64] = [:]

    private init() {
        #if arch(arm64)
        if let h = iokitHandle {
            if let s = dlsym(h, "IOAVServiceCreateWithService") {
                createWithServiceFn = unsafeBitCast(s, to: IOAVServiceCreateWithServiceFn.self)
            }
            if let s = dlsym(h, "IOAVServiceReadI2C") {
                readI2CFn = unsafeBitCast(s, to: IOAVServiceReadI2CFn.self)
            }
            if let s = dlsym(h, "IOAVServiceWriteI2C") {
                writeI2CFn = unsafeBitCast(s, to: IOAVServiceWriteI2CFn.self)
            }
        }
        #else
        if let cg = cgHandle, let s = dlsym(cg, "CGDisplayIOServicePort") {
            displayPortFn = unsafeBitCast(s, to: CGDisplayIOServicePortFn.self)
        }
        if let h = iokitHandle {
            if let s = dlsym(h, "IOFBGetI2CInterfaceCount") {
                getBusCountFn = unsafeBitCast(s, to: IOFBGetI2CInterfaceCountFn.self)
            }
            if let s = dlsym(h, "IOFBCopyI2CInterfaceForBus") {
                copyBusFn = unsafeBitCast(s, to: IOFBCopyI2CInterfaceForBusFn.self)
            }
            if let s = dlsym(h, "IOI2CInterfaceOpen") {
                i2cOpenFn = unsafeBitCast(s, to: IOI2CInterfaceOpenFn.self)
            }
            if let s = dlsym(h, "IOI2CSendRequest") {
                i2cSendFn = unsafeBitCast(s, to: IOI2CSendRequestFn.self)
            }
            if let s = dlsym(h, "IOI2CInterfaceClose") {
                i2cCloseFn = unsafeBitCast(s, to: IOI2CInterfaceCloseFn.self)
            }
        }
        #endif
    }

    func refreshServices(externalDisplayIDs: [CGDirectDisplayID]) {
        queue.async { [weak self] in
            self?.rebuildServiceMap(externalDisplayIDs: externalDisplayIDs)
        }
    }

    func probeDisplay(
        _ displayID: CGDirectDisplayID,
        externalDisplayIDs: [CGDirectDisplayID],
        rebuild: Bool = true,
        completion: @escaping @Sendable (DDCProbeResult) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            if rebuild {
                self.rebuildServiceMap(externalDisplayIDs: externalDisplayIDs)
            }
            guard self.hasTransport(for: displayID) else {
                completion(DDCProbeResult(supported: false, brightness: nil, contrast: nil, volume: nil))
                return
            }
            let b = self.readVCPSync(DDCVCP.brightness.rawValue, for: displayID)
            let c = self.readVCPSync(DDCVCP.contrast.rawValue, for: displayID)
            let v = self.readVCPSync(DDCVCP.audioVolume.rawValue, for: displayID)
            let ok = (b != nil) || (c != nil) || (v != nil)
            completion(DDCProbeResult(supported: ok, brightness: b, contrast: c, volume: v))
        }
    }

    func setVCP(_ vcp: DDCVCP, value: UInt16, for displayID: CGDirectDisplayID, immediate: Bool = false) {
        let key = WriteKey(displayID: displayID, vcp: vcp.rawValue)
        queue.async { [weak self] in
            guard let self else { return }
            if immediate {
                self.pendingWrites.removeValue(forKey: key)
                self.writeVCPSync(vcp.rawValue, value: value, for: displayID)
                self.lastWriteTime[key] = DispatchTime.now().uptimeNanoseconds
                return
            }

            self.pendingWrites[key] = PendingWrite(displayID: displayID, vcp: vcp.rawValue, value: value)
            let now = DispatchTime.now().uptimeNanoseconds
            let last = self.lastWriteTime[key] ?? 0
            let elapsed = now >= last ? (now - last) : 0
            let minIntervalNs: UInt64 = 65_000_000
            if now >= last && elapsed >= minIntervalNs {
                self.flushPendingWrite(for: key)
            } else if !self.scheduledFlushKeys.contains(key) {
                self.scheduledFlushKeys.insert(key)
                let delayNs = minIntervalNs - min(minIntervalNs, elapsed)
                self.queue.asyncAfter(deadline: .now() + .nanoseconds(Int(delayNs))) { [weak self] in
                    guard let self else { return }
                    self.scheduledFlushKeys.remove(key)
                    self.flushPendingWrite(for: key)
                }
            }
        }
    }

    private func flushPendingWrite(for key: WriteKey) {
        guard let item = pendingWrites.removeValue(forKey: key) else { return }
        writeVCPSync(item.vcp, value: item.value, for: item.displayID)
        lastWriteTime[key] = DispatchTime.now().uptimeNanoseconds
    }

    // MARK: - Transport Mapping & Low-Level I2C

    private func rebuildServiceMap(externalDisplayIDs: [CGDirectDisplayID]) {
        #if arch(arm64)
        servicesByDisplay.removeAll()
        guard let createFn = createWithServiceFn, !externalDisplayIDs.isEmpty else { return }
        guard let matching = IOServiceMatching("DCPAVServiceProxy") else { return }

        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }

        struct Candidate {
            let serviceObj: AnyObject
            let vendorID: UInt32?
            let productID: UInt32?
        }

        var candidates: [Candidate] = []
        var entry = IOIteratorNext(iter)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iter)
            }
            if let loc = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
               loc == "Embedded" {
                continue
            }
            guard let avRef = createFn(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            let attrs = extractProductAttributes(from: entry)
            candidates.append(Candidate(serviceObj: avRef, vendorID: attrs.vendorID, productID: attrs.productID))
        }

        var usedIndices = Set<Int>()
        for did in externalDisplayIDs {
            let v = CGDisplayVendorNumber(did)
            let p = CGDisplayModelNumber(did)
            if let idx = candidates.indices.first(where: { !usedIndices.contains($0) && candidates[$0].vendorID == v && candidates[$0].productID == p }) {
                servicesByDisplay[did] = candidates[idx].serviceObj
                usedIndices.insert(idx)
            }
        }
        // Dự phòng: ghép các màn hình rời còn lại theo thứ tự IORegistry.
        let unmatched = externalDisplayIDs.filter { servicesByDisplay[$0] == nil }
        let remainingCandidates = candidates.indices.filter { !usedIndices.contains($0) }
        for (did, cIdx) in zip(unmatched, remainingCandidates) {
            servicesByDisplay[did] = candidates[cIdx].serviceObj
        }
        #else
        _ = externalDisplayIDs
        #endif
    }

    #if arch(arm64)
    private func extractProductAttributes(from entry: io_registry_entry_t) -> (vendorID: UInt32?, productID: UInt32?) {
        var current: io_registry_entry_t = entry
        IOObjectRetain(current)
        defer {
            if current != 0 { IOObjectRelease(current) }
        }
        for _ in 0..<5 {
            if let dict = IORegistryEntryCreateCFProperty(current, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let prod = dict["ProductAttributes"] as? [String: Any] {
                let v = (prod["LegacyManufacturerID"] as? NSNumber)?.uint32Value
                    ?? (prod["ManufacturerID"] as? NSNumber)?.uint32Value
                let p = (prod["ProductID"] as? NSNumber)?.uint32Value
                return (v, p)
            }
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            current = 0
            if kr != KERN_SUCCESS || parent == 0 { break }
            current = parent
        }
        return (nil, nil)
    }
    #endif

    private func hasTransport(for displayID: CGDirectDisplayID) -> Bool {
        #if arch(arm64)
        return servicesByDisplay[displayID] != nil
        #else
        return (displayPortFn?(displayID) ?? 0) != 0
        #endif
    }

    private func writeVCPSync(_ vcp: UInt8, value: UInt16, for displayID: CGDirectDisplayID) {
        var packet: [UInt8] = [
            0x84,
            0x03,
            vcp,
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
            0x00,
        ]
        packet[5] = checksum(chipAddress: 0x6E, dataAddress: 0x51, payload: Array(packet[0..<5]))

        #if arch(arm64)
        guard let svc = servicesByDisplay[displayID], let writeFn = writeI2CFn else { return }
        for attempt in 0..<2 {
            let kr = packet.withUnsafeMutableBufferPointer { buf in
                writeFn(svc, 0x37, 0x51, buf.baseAddress, UInt32(buf.count))
            }
            if kr == KERN_SUCCESS { return }
            if attempt == 0 { usleep(15_000) }
        }
        #else
        var dummy: [UInt8] = []
        _ = performIntelI2C(displayID: displayID, send: &packet, reply: nil, replyBuf: &dummy)
        #endif
    }

    private func readVCPSync(_ vcp: UInt8, for displayID: CGDirectDisplayID) -> (current: UInt16, max: UInt16)? {
        var send: [UInt8] = [0x82, 0x01, vcp, 0x00]
        send[3] = checksum(chipAddress: 0x6E, dataAddress: 0x51, payload: Array(send[0..<3]))

        #if arch(arm64)
        guard let svc = servicesByDisplay[displayID],
              let writeFn = writeI2CFn,
              let readFn = readI2CFn else { return nil }
        for _ in 0..<2 {
            let wkr = send.withUnsafeMutableBufferPointer { buf in
                writeFn(svc, 0x37, 0x51, buf.baseAddress, UInt32(buf.count))
            }
            if wkr != KERN_SUCCESS {
                usleep(20_000)
                continue
            }
            usleep(42_000)
            var reply = [UInt8](repeating: 0, count: 12)
            let rkr = reply.withUnsafeMutableBufferPointer { buf in
                readFn(svc, 0x37, 0x51, buf.baseAddress, UInt32(buf.count))
            }
            guard rkr == KERN_SUCCESS, reply.count >= 11 else { continue }
            if reply[2] == 0x02 && reply[3] == 0x00 && reply[4] == vcp {
                let maxVal = (UInt16(reply[6]) << 8) | UInt16(reply[7])
                let curVal = (UInt16(reply[8]) << 8) | UInt16(reply[9])
                if maxVal > 0 { return (min(curVal, maxVal), maxVal) }
            }
            usleep(20_000)
        }
        return nil
        #else
        var reply = [UInt8](repeating: 0, count: 12)
        if performIntelI2C(displayID: displayID, send: &send, reply: true, replyBuf: &reply),
           reply.count >= 11,
           reply[2] == 0x02 && reply[3] == 0x00 && reply[4] == vcp {
            let maxVal = (UInt16(reply[6]) << 8) | UInt16(reply[7])
            let curVal = (UInt16(reply[8]) << 8) | UInt16(reply[9])
            if maxVal > 0 { return (min(curVal, maxVal), maxVal) }
        }
        return nil
        #endif
    }

    private func checksum(chipAddress: UInt8, dataAddress: UInt8, payload: [UInt8]) -> UInt8 {
        var xor = chipAddress ^ dataAddress
        for byte in payload { xor ^= byte }
        return xor
    }

    #if arch(x86_64)
    private func performIntelI2C(
        displayID: CGDirectDisplayID,
        send: inout [UInt8],
        reply: Bool?,
        replyBuf: inout [UInt8]
    ) -> Bool {
        guard let portFn = displayPortFn,
              let countFn = getBusCountFn,
              let copyBus = copyBusFn,
              let openFn = i2cOpenFn,
              let sendFn = i2cSendFn,
              let closeFn = i2cCloseFn else { return false }

        let service = portFn(displayID)
        guard service != 0 else { return false }
        var busCount: IOItemCount = 0
        guard countFn(service, &busCount) == KERN_SUCCESS, busCount > 0 else { return false }

        for bus in 0..<busCount {
            var iface: io_service_t = 0
            guard copyBus(service, IOOptionBits(bus), &iface) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iface) }

            var connect: IOI2CConnectRef?
            guard openFn(iface, 0, &connect) == KERN_SUCCESS, let conn = connect else { continue }
            defer { _ = closeFn(conn, 0) }

            var req = IOI2CRequest()
            req.commFlags = 0
            req.sendAddress = 0x6E
            req.sendSubAddress = 0x51
            req.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
            req.sendBytes = UInt32(send.count)
            req.minReplyDelay = 40_000_000

            if reply == true {
                req.replyAddress = 0x6F
                req.replySubAddress = 0x51
                req.replyTransactionType = IOOptionBits(kIOI2CDDCciReplyTransactionType)
                req.replyBytes = UInt32(replyBuf.count)
            } else {
                req.replyTransactionType = IOOptionBits(kIOI2CNoTransactionType)
            }

            let status = send.withUnsafeMutableBufferPointer { sPtr -> IOReturn in
                req.sendBuffer = unsafeBitCast(sPtr.baseAddress, to: vm_address_t.self)
                if reply == true {
                    return replyBuf.withUnsafeMutableBufferPointer { rPtr in
                        req.replyBuffer = unsafeBitCast(rPtr.baseAddress, to: vm_address_t.self)
                        return sendFn(conn, 0, &req)
                    }
                } else {
                    return sendFn(conn, 0, &req)
                }
            }
            if status == KERN_SUCCESS && req.result == KERN_SUCCESS {
                return true
            }
        }
        return false
    }
    #endif
}
