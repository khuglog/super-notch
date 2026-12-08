// Super Notch — Thêm độ phân giải HiDPI mà macOS không tự cho chọn, bằng tệp ghi đè màn hình (display override plist)
// trong /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<hex>/DisplayProductID-<hex> (cách chính của BetterDisplay).
// Không dùng màn hình ảo + phản chiếu. Ghi tệp cần quyền quản trị (một lệnh osascript duy nhất); SIP không liên quan.
// macOS chỉ đọc lại tệp khi màn hình khởi tạo lại: màn hình rời → rút/cắm cáp (hoặc tắt rồi bật bằng CGSConfigureDisplayEnabled),
// màn hình tích hợp → khởi động lại máy.

import AppKit
import CoreGraphics
import Foundation

// MARK: - Kiểu dữ liệu

/// Một cỡ HiDPI tính theo điểm logic ("trông như" W×H, vùng vẽ thật 2W×2H).
struct HiDPISize: Hashable, Comparable, Codable, Sendable {
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// Đọc dạng lưu "1920x1200".
    init?(key: String) {
        let parts = key.lowercased().split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 else { return nil }
        self.init(width: w, height: h)
    }

    var label: String { "\(width)×\(height)" }
    var key: String { "\(width)x\(height)" }

    static func < (lhs: HiDPISize, rhs: HiDPISize) -> Bool {
        lhs.width != rhs.width ? lhs.width < rhs.width : lhs.height < rhs.height
    }
}

/// Định danh tệp ghi đè: mã nhà sản xuất + mã sản phẩm (hex chữ thường, không số 0 đầu — đúng cách macOS đặt tên).
struct DisplayOverrideKey: Hashable, Codable, Sendable, Identifiable {
    let vendor: UInt32
    let product: UInt32

    static let libraryRoot = "/Library/Displays/Contents/Resources/Overrides"
    static let systemRoot = "/System/Library/Displays/Contents/Resources/Overrides"
    /// 'unkn': mã macOS gán cho màn hình không đọc được EDID. Ghi đè vào đây sẽ dính mọi màn hình lạ, nên chặn.
    private static let unknownVendor: UInt32 = 0x756E_6B6E

    init(vendor: UInt32, product: UInt32) {
        self.vendor = vendor
        self.product = product
    }

    init?(displayID: CGDirectDisplayID) {
        let v = CGDisplayVendorNumber(displayID)
        let p = CGDisplayModelNumber(displayID)
        guard v != 0, v != 0xFFFF_FFFF, v != Self.unknownVendor, p != 0xFFFF_FFFF else { return nil }
        self.init(vendor: v, product: p)
    }

    var id: String { "\(vendorHex):\(productHex)" }
    var vendorHex: String { String(vendor, radix: 16) }
    var productHex: String { String(product, radix: 16) }
    var vendorFolder: String { "DisplayVendorID-\(vendorHex)" }
    var productFile: String { "DisplayProductID-\(productHex)" }
    var libraryDir: String { "\(Self.libraryRoot)/\(vendorFolder)" }
    var libraryPath: String { "\(libraryDir)/\(productFile)" }
    var systemPath: String { "\(Self.systemRoot)/\(vendorFolder)/\(productFile)" }
}

/// Cách mã hoá một mục trong `scale-resolutions` (mọi trường là UInt32 big-endian).
/// - Mac chip Apple: `backing8` = [2W, 2H]. SkyLight (`GenerateModeListForDisplay`) chỉ nhận dạng này, giống mọi tệp Apple
///   viết cho màn đời Apple Silicon (Studio Display, MacBook Pro 14/16, MacBook Air). Đã kiểm chứng trên Mac mini M4, macOS 27:
///   dạng 16 byte bị bỏ qua, dạng 8 byte hiện đủ 1440×900 → 2240×1400 HiDPI trên màn 2560×1600 sau khi khởi tạo lại màn hình.
/// - Mac Intel: `backing16` = [2W, 2H, 0x1, 0x00200000] (IOFramebuffer, dạng one-key-hidpi).
/// Các dạng còn lại chỉ để đọc / gỡ tệp do bản cũ ghi.
enum HiDPIEntryFormat: String, CaseIterable, Sendable {
    case backing8
    case backing16
    case backing12
    case logical12
    case backingBoth

    static var current: HiDPIEntryFormat {
        #if arch(arm64)
        return .backing8
        #else
        // Bản x86_64 vẫn có thể chạy qua Rosetta trên Mac chip Apple.
        return HiDPIEntryFormat.isTranslated ? .backing8 : .backing16
        #endif
    }

    private static var isTranslated: Bool {
        var flag: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &flag, &size, nil, 0) == 0 && flag == 1
    }
}

struct HiDPICandidate: Identifiable, Hashable {
    let size: HiDPISize
    /// macOS đang tự cho chọn cỡ này dạng HiDPI (không phải nhờ tệp của Super Notch).
    let alreadyAvailable: Bool
    /// Có trong tệp ghi đè Super Notch đã cài.
    let installed: Bool
    /// Vùng vẽ 2W rộng hơn mức máy đang chạy được: vẫn cho chọn nhưng đánh dấu.
    let mayNotBeSupported: Bool
    let recommended: Bool
    let aspectMismatch: Bool

    var id: String { size.key }
    var selectable: Bool { installed || !alreadyAvailable }
}

struct HiDPIDisplayAnalysis {
    let displayID: CGDirectDisplayID
    let key: DisplayOverrideKey
    let nativeWidth: Int
    let nativeHeight: Int
    let aspectLabel: String
    let backingLimit: Int
    /// Mọi cỡ HiDPI macOS đang cho chọn (kể cả cỡ đến từ tệp của Super Notch).
    let offeredNow: Set<HiDPISize>
    let installedSizes: [HiDPISize]
    let candidates: [HiDPICandidate]
    let recommendedSelection: Set<HiDPISize>
    /// Bộ cỡ nút "Mở khoá HiDPI" cài một lần: mọi cỡ quen thuộc còn thiếu từ ½ bề ngang gốc tới bằng gốc
    /// (đúng tỉ lệ, trong giới hạn máy chạy được), cộng các cỡ đề xuất.
    let unlockSelection: Set<HiDPISize>

    static let minCustomWidth = 640
    static let minCustomHeight = 360

    /// Cỡ đã cài nhưng macOS chưa nạp (cần khởi tạo lại màn hình).
    var installedButNotLoaded: Bool {
        !installedSizes.isEmpty && !Set(installedSizes).isSubset(of: offeredNow)
    }

    func candidate(for size: HiDPISize) -> HiDPICandidate {
        if let c = candidates.first(where: { $0.size == size }) { return c }
        let installed = installedSizes.contains(size)
        return HiDPICandidate(
            size: size,
            alreadyAvailable: offeredNow.contains(size) && !installed,
            installed: installed,
            mayNotBeSupported: size.width * 2 > backingLimit,
            recommended: false,
            aspectMismatch: size.width * nativeHeight != size.height * nativeWidth
        )
    }

    enum CustomCheck {
        case ok(HiDPISize, note: String?)
        case invalid(String)
    }

    func validateCustom(widthText: String, heightText: String) -> CustomCheck {
        guard let w = Int(widthText.trimmingCharacters(in: .whitespaces)),
              let h = Int(heightText.trimmingCharacters(in: .whitespaces)), w > 0, h > 0 else {
            return .invalid(L("Nhập chiều rộng và chiều cao bằng số", "Enter the width and height as numbers"))
        }
        guard w >= Self.minCustomWidth, h >= Self.minCustomHeight else {
            return .invalid(L("Nhỏ nhất \(Self.minCustomWidth)×\(Self.minCustomHeight)", "The minimum is \(Self.minCustomWidth)×\(Self.minCustomHeight)"))
        }
        guard w <= nativeWidth, h <= nativeHeight else {
            return .invalid(L("Lớn nhất bằng độ phân giải gốc \(nativeWidth)×\(nativeHeight)",
                              "The maximum is the native resolution, \(nativeWidth)×\(nativeHeight)"))
        }
        let size = HiDPISize(width: w, height: h)
        let c = candidate(for: size)
        if c.alreadyAvailable && !c.installed {
            return .invalid(L("macOS đã có sẵn \(size.label) HiDPI", "macOS already offers \(size.label) HiDPI"))
        }
        if c.mayNotBeSupported {
            return .ok(size, note: L("\(size.label) rộng hơn mức máy đang chạy được, có thể không hiện",
                                     "\(size.label) is wider than this Mac currently drives and may not show up"))
        }
        if c.aspectMismatch {
            return .ok(size, note: L("Tỉ lệ \(size.label) khác màn hình (\(aspectLabel)), có thể có viền đen",
                                     "\(size.label) has a different aspect from the display (\(aspectLabel)); you may see black bars"))
        }
        return .ok(size, note: nil)
    }
}

enum HiDPIAnalysisResult {
    case ready(HiDPIDisplayAnalysis)
    case blocked(String)
}

struct InstalledHiDPIOverride: Identifiable, Hashable {
    let key: DisplayOverrideKey
    let displayName: String
    let sizes: [HiDPISize]
    let createdFile: Bool
    /// Cách mã hoá lúc cài (`HiDPIEntryFormat.rawValue`).
    let format: String?

    var id: String { key.id }
    /// Tệp do bản cũ ghi bằng dạng khác (ví dụ 16 byte trên Mac chip Apple): cho bấm Cập nhật để ghi lại đúng dạng.
    var formatIsStale: Bool { format != HiDPIEntryFormat.current.rawValue }
}

// MARK: - Đọc chế độ màn hình

enum HiDPIModeReader {
    struct Snapshot {
        let nativeWidth: Int
        let nativeHeight: Int
        let hidpi: Set<HiDPISize>
    }

    static func allModes(_ displayID: CGDirectDisplayID) -> [CGDisplayMode] {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue!] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode]) ?? []
    }

    static func hidpiSizes(_ displayID: CGDirectDisplayID) -> Set<HiDPISize> {
        Set(allModes(displayID).filter { $0.pixelWidth > $0.width }.map { HiDPISize(width: $0.width, height: $0.height) })
    }

    static func snapshot(_ displayID: CGDirectDisplayID) -> Snapshot? {
        let modes = allModes(displayID)
        guard !modes.isEmpty else { return nil }
        let nativeFlag = UInt32(kDisplayModeNativeFlag)
        let native: (Int, Int)
        if let m = modes.first(where: { $0.ioFlags & nativeFlag != 0 }) {
            native = (m.pixelWidth, m.pixelHeight)
        } else if let m = modes.filter({ $0.pixelWidth == $0.width })
                    .max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) {
            native = (m.pixelWidth, m.pixelHeight)
        } else {
            return nil
        }
        let hidpi = Set(modes.filter { $0.pixelWidth > $0.width }.map { HiDPISize(width: $0.width, height: $0.height) })
        return Snapshot(nativeWidth: native.0, nativeHeight: native.1, hidpi: hidpi)
    }
}

// MARK: - Sinh cỡ đề xuất

enum HiDPICandidates {
    /// Cỡ quen thuộc theo từng tỉ lệ; chỉ giữ cỡ đúng tỉ lệ màn hình và không vượt độ phân giải gốc.
    static let wellKnown: [HiDPISize] = [
        // 16:10
        (1152, 720), (1280, 800), (1440, 900), (1600, 1000), (1680, 1050), (1728, 1080), (1920, 1200),
        (2048, 1280), (2304, 1440), (2560, 1600), (2880, 1800), (3200, 2000), (3360, 2100), (3840, 2400),
        // 16:9
        (1280, 720), (1600, 900), (1920, 1080), (2048, 1152), (2304, 1296), (2560, 1440), (2880, 1620),
        (3008, 1692), (3200, 1800), (3360, 1890), (3840, 2160), (4096, 2304), (5120, 2880),
        // 3:2
        (1440, 960), (1680, 1120), (1920, 1280), (2160, 1440), (2256, 1504), (2400, 1600), (3000, 2000),
        // 21:9
        (1280, 540), (1720, 720), (2560, 1080), (3440, 1440),
        // 4:3, 5:4
        (1024, 768), (1280, 960), (1400, 1050), (1600, 1200), (1280, 1024),
        // 32:9
        (2560, 720), (3840, 1080), (5120, 1440),
    ].map { HiDPISize(width: $0.0, height: $0.1) }

    private static let wellKnownSet = Set(wellKnown)

    static func gcd(_ a: Int, _ b: Int) -> Int {
        var (x, y) = (abs(a), abs(b))
        while y != 0 { (x, y) = (y, x % y) }
        return max(x, 1)
    }

    static func aspectLabel(width: Int, height: Int) -> String {
        let g = gcd(width, height)
        let a = width / g, b = height / g
        switch (a, b) {
        case (8, 5): return "16:10"
        case (64, 27), (43, 18), (12, 5): return "21:9"
        default: return "\(a):\(b)"
        }
    }

    static func sameAspect(_ s: HiDPISize, nativeW: Int, nativeH: Int) -> Bool {
        s.width * nativeH == s.height * nativeW
    }

    /// Nhỏ nhất khoảng 1/3 độ phân giải gốc (nhỏ hơn thì chữ quá to, không ai dùng).
    static func minimumWidth(nativeW: Int) -> Int { (nativeW + 2) / 3 }

    /// Lưới cỡ đúng tỉ lệ, cạnh chẵn, từ độ phân giải gốc lùi dần (bước ≈ 1/16 bề ngang) xuống khoảng 1/3.
    static func gridSizes(nativeW: Int, nativeH: Int) -> [HiDPISize] {
        guard nativeW > 0, nativeH > 0 else { return [] }
        let g = gcd(nativeW, nativeH)
        var ua = nativeW / g, ub = nativeH / g
        if ua % 2 != 0 || ub % 2 != 0 {
            ua *= 2
            ub *= 2
        }
        let minW = minimumWidth(nativeW: nativeW)
        let stepUnits = max(1, Int((Double(nativeW) / 16.0 / Double(ua)).rounded()))
        let step = stepUnits * ua
        var w = (nativeW / ua) * ua
        var out: [HiDPISize] = []
        while w >= minW && w > 0 {
            out.append(HiDPISize(width: w, height: w / ua * ub))
            w -= step
        }
        return out
    }

    static func wellKnownSizes(nativeW: Int, nativeH: Int) -> [HiDPISize] {
        let minW = minimumWidth(nativeW: nativeW)
        return wellKnown.filter {
            $0.width >= minW && $0.width <= nativeW && $0.height <= nativeH
                && $0.width % 2 == 0 && $0.height % 2 == 0
                && sameAspect($0, nativeW: nativeW, nativeH: nativeH)
        }
    }

    /// Chọn sẵn: cỡ quen thuộc còn thiếu nằm trong khoảng 50–80% bề ngang gốc (chỗ HiDPI đáng dùng nhất);
    /// không có thì lấy tối đa 4 cỡ lưới lớn nhất trong khoảng đó.
    static func recommended(missing: [HiDPISize], nativeW: Int) -> Set<HiDPISize> {
        let lo = nativeW / 2
        let hi = nativeW * 4 / 5
        let inRange = missing.filter { $0.width >= lo && $0.width <= hi }
        let known = inRange.filter { wellKnownSet.contains($0) }
        if !known.isEmpty { return Set(known) }
        return Set(inRange.sorted(by: >).prefix(4))
    }
}

// MARK: - Tệp ghi đè (plist)

enum HiDPIOverrideFile {
    enum Marker {
        /// Các cỡ Super Notch đã thêm ("1920x1200").
        static let sizes = "SuperNotchAddedResolutions"
        /// Đúng các mục Data Super Notch đã thêm vào `scale-resolutions` (để gỡ chính xác dù sau này đổi cách mã hoá).
        static let entries = "SuperNotchAddedEntries"
        /// true: trước đó chưa có tệp trong /Library, gỡ là xoá hẳn tệp.
        static let createdFile = "SuperNotchCreatedFile"
        static let format = "SuperNotchEntryFormat"

        static let all = [sizes, entries, createdFile, format]
    }

    static let scaleKey = "scale-resolutions"

    /// Nơi duy nhất mã hoá mục `scale-resolutions` (xem `HiDPIEntryFormat`).
    static func encodeEntries(for size: HiDPISize, format: HiDPIEntryFormat) -> [Data] {
        func pack(_ fields: [UInt32]) -> Data {
            var d = Data(capacity: fields.count * 4)
            for f in fields {
                withUnsafeBytes(of: f.bigEndian) { d.append(contentsOf: $0) }
            }
            return d
        }
        let w = UInt32(size.width), h = UInt32(size.height)
        switch format {
        case .backing8: return [pack([w * 2, h * 2])]
        case .backing16: return [pack([w * 2, h * 2, 0x1, 0x0020_0000])]
        case .backing12: return [pack([w * 2, h * 2, 0x1])]
        case .logical12: return [pack([w, h, 0x1])]
        case .backingBoth: return [pack([w * 2, h * 2, 0x1]), pack([w * 2, h * 2, 0x1, 0x0020_0000])]
        }
    }

    static func read(at path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    static func hasMarker(_ dict: [String: Any]) -> Bool {
        dict[Marker.sizes] != nil || dict[Marker.entries] != nil
    }

    static func ourSizes(in dict: [String: Any]?) -> [HiDPISize] {
        ((dict?[Marker.sizes] as? [String]) ?? []).compactMap(HiDPISize.init(key:)).sorted(by: >)
    }

    /// Bỏ mọi thứ Super Notch đã thêm, giữ nguyên phần của Apple / BetterDisplay / công cụ khác.
    static func stripped(_ dict: [String: Any]) -> [String: Any] {
        var d = dict
        let ours = Set((d[Marker.entries] as? [Data]) ?? [])
        if var list = d[scaleKey] as? [Any] {
            list.removeAll { item in (item as? Data).map { ours.contains($0) } ?? false }
            if list.isEmpty {
                d.removeValue(forKey: scaleKey)
            } else {
                d[scaleKey] = list
            }
        }
        for k in Marker.all { d.removeValue(forKey: k) }
        return d
    }

    /// Ghép cỡ mới vào từ điển gốc (tệp sẵn có trong /Library, hoặc tệp của Apple trong /System, hoặc rỗng).
    /// Cỡ nào đã có sẵn mục giống hệt (do công cụ khác ghi) thì không thêm và không tính là của Super Notch.
    static func build(
        base: [String: Any],
        key: DisplayOverrideKey,
        sizes: [HiDPISize],
        format: HiDPIEntryFormat,
        createdFile: Bool
    ) -> (dict: [String: Any], added: [HiDPISize]) {
        var d = stripped(base)
        d["DisplayVendorID"] = Int(key.vendor)
        d["DisplayProductID"] = Int(key.product)
        // Không tự điền DisplayProductName: macOS lấy tên từ EDID; ghi tên vào đây sẽ ghim tên đó trong Cài đặt hệ thống.
        var list = (d[scaleKey] as? [Any]) ?? []
        var present = Set(list.compactMap { $0 as? Data })
        var addedSizes: [HiDPISize] = []
        var addedEntries: [Data] = []
        for size in Set(sizes).sorted(by: >) {
            let fresh = encodeEntries(for: size, format: format).filter { !present.contains($0) }
            guard !fresh.isEmpty else { continue }
            list.append(contentsOf: fresh.map { $0 as Any })
            present.formUnion(fresh)
            addedEntries += fresh
            addedSizes.append(size)
        }
        d[scaleKey] = list
        if !addedSizes.isEmpty {
            d[Marker.sizes] = addedSizes.map(\.key)
            d[Marker.entries] = addedEntries
            d[Marker.createdFile] = createdFile
            d[Marker.format] = format.rawValue
        }
        return (d, addedSizes)
    }

    static func serialize(_ dict: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }
}

// MARK: - Lệnh quản trị (một lệnh osascript duy nhất)

enum HiDPIPrivilegedOutcome: Sendable, Equatable {
    case success
    case cancelled
    case failed(String)
}

enum HiDPIPrivileged {
    /// Đường dẫn chỉ gồm ký tự an toàn (chữ, số, / . _ -): mọi đường dẫn ở đây đều dựng từ mã số và thư mục cố định.
    static func isSafePath(_ s: String) -> Bool {
        guard s.hasPrefix("/"), !s.contains("..") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-")
        return s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func installCommand(tempPath: String, key: DisplayOverrideKey) -> String {
        "/bin/mkdir -p \(shellQuote(key.libraryDir)) && /usr/bin/install -m 644 -o root -g wheel \(shellQuote(tempPath)) \(shellQuote(key.libraryPath))"
    }

    static func removeCommand(key: DisplayOverrideKey) -> String {
        "/bin/rm -f \(shellQuote(key.libraryPath)) && (/bin/rmdir \(shellQuote(key.libraryDir)) 2>/dev/null || true)"
    }

    /// Chạy đồng bộ (gọi ngoài luồng chính). Người dùng bấm Huỷ ở hộp mật khẩu → lỗi -128 → `.cancelled`.
    static func run(shell: String, prompt: String) -> HiDPIPrivilegedOutcome {
        let script = "do shell script \(appleScriptString(shell)) with prompt \(appleScriptString(prompt)) with administrator privileges"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return .failed(error.localizedDescription)
        }
        p.waitUntilExit()
        let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if p.terminationStatus == 0 { return .success }
        if msg.contains("-128") { return .cancelled }
        var clean = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = clean.range(of: "execution error: ") { clean = String(clean[r.upperBound...]) }
        return .failed(String(clean.prefix(140)))
    }
}

// MARK: - Bộ quản lý

@MainActor
final class HiDPIOverrideManager: ObservableObject {
    static let shared = HiDPIOverrideManager()

    struct Status: Equatable {
        enum Kind: Equatable {
            case working
            case info
            case success
            case warning
            case error
        }

        let kind: Kind
        let text: String
        let key: DisplayOverrideKey?
    }

    private enum Operation {
        case install
        case remove
        case reconnect
    }

    private enum ReinitOutcome {
        case done
        case notAllowed
        case couldNotDisable
        case reenableFailed
    }

    @Published private(set) var installed: [DisplayOverrideKey: InstalledHiDPIOverride] = [:]
    @Published private(set) var status: Status?
    @Published private(set) var busyKey: DisplayOverrideKey?
    /// Tăng sau mỗi lần cài / gỡ / kết nối lại xong để giao diện tính lại.
    @Published private(set) var revision = 0
    /// Màn hình đang mở trình thêm HiDPI trên tai thỏ. Giữ ở đây để không mất khi tai thỏ thu lại lúc hiện hộp mật khẩu.
    @Published var editorDisplayID: CGDirectDisplayID?

    private var localState: [String: LocalRecord] = [:]
    /// Màn hình đang trong khoảng tắt tạm để nạp tệp: nếu app bị thoát đúng lúc này thì bật lại trước khi thoát.
    private var pendingReenableID: CGDirectDisplayID?
    private var terminateObserver: NSObjectProtocol?

    private init() {
        localState = Self.loadLocalState()
        reloadInstalled()
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                HiDPIOverrideManager.shared.reenablePendingDisplay()
            }
        }
    }

    private func reenablePendingDisplay() {
        guard let id = pendingReenableID else { return }
        pendingReenableID = nil
        if CGDisplayIsActive(id) == 0 { _ = Self.setDisplayEnabled(id, true) }
    }

    var isBusy: Bool { busyKey != nil }

    var sortedInstalled: [InstalledHiDPIOverride] {
        installed.values.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    func installedOverride(forDisplayID displayID: CGDirectDisplayID) -> InstalledHiDPIOverride? {
        guard let key = DisplayOverrideKey(displayID: displayID) else { return nil }
        return installed[key]
    }

    func addedSizes(forDisplayID displayID: CGDirectDisplayID) -> Set<HiDPISize> {
        Set(installedOverride(forDisplayID: displayID)?.sizes ?? [])
    }

    // MARK: Trình sửa trên tai thỏ

    func openEditor(for displayID: CGDirectDisplayID) {
        editorDisplayID = displayID
        if status?.kind != .working { status = nil }
    }

    func closeEditor() {
        editorDisplayID = nil
        if status?.kind != .working { status = nil }
    }

    /// Đổi màn hình ở menu chọn khi trình sửa đang mở → trình sửa theo màn hình mới (trừ lúc đang tắt-bật màn hình).
    func followSelection(_ displayID: CGDirectDisplayID) {
        guard let current = editorDisplayID, current != displayID, busyKey == nil else { return }
        editorDisplayID = VirtualDisplayManager.shared.isVirtual(displayID) ? nil : displayID
        status = nil
    }

    // MARK: Phân tích

    func analyze(_ displayID: CGDirectDisplayID) -> HiDPIAnalysisResult {
        if VirtualDisplayManager.shared.isVirtual(displayID) {
            return .blocked(L("Màn hình ảo không dùng tệp ghi đè HiDPI.", "Virtual displays don't use HiDPI override files."))
        }
        guard let key = DisplayOverrideKey(displayID: displayID) else {
            return .blocked(L("Không đọc được mã nhà sản xuất của màn hình này.", "Couldn't read this display's vendor and product IDs."))
        }
        let rotation = Int(CGDisplayRotation(displayID).rounded())
        if rotation % 180 != 0 {
            return .blocked(L("Xoay màn hình về 0° rồi mở lại.", "Rotate the display back to 0° first."))
        }
        guard let snap = HiDPIModeReader.snapshot(displayID) else {
            return .blocked(L("Chưa đọc được các chế độ của màn hình này.", "Couldn't read this display's modes."))
        }
        let nw = snap.nativeWidth, nh = snap.nativeHeight
        let ours = installed[key]?.sizes ?? []
        let oursSet = Set(ours)
        let limit = backingWidthLimit()
        let minW = HiDPICandidates.minimumWidth(nativeW: nw)

        var sizes = Set(HiDPICandidates.gridSizes(nativeW: nw, nativeH: nh))
        sizes.formUnion(HiDPICandidates.wellKnownSizes(nativeW: nw, nativeH: nh))
        sizes.formUnion(oursSet)
        sizes.formUnion(snap.hidpi.filter { $0.width >= minW && $0.width <= nw && $0.height <= nh })
        let available = snap.hidpi.subtracting(oursSet)

        let base = sizes.sorted().map { s in
            HiDPICandidate(
                size: s,
                alreadyAvailable: available.contains(s),
                installed: oursSet.contains(s),
                mayNotBeSupported: s.width * 2 > limit,
                recommended: false,
                aspectMismatch: !HiDPICandidates.sameAspect(s, nativeW: nw, nativeH: nh)
            )
        }
        let missing = base.filter { !$0.alreadyAvailable && !$0.installed && !$0.mayNotBeSupported && !$0.aspectMismatch }.map(\.size)
        let rec = HiDPICandidates.recommended(missing: missing, nativeW: nw)
        let wellKnown = Set(HiDPICandidates.wellKnownSizes(nativeW: nw, nativeH: nh))
        let unlock = Set(missing.filter { $0.width * 2 >= nw && wellKnown.contains($0) }).union(rec)
        let candidates = base.map { c in
            HiDPICandidate(
                size: c.size,
                alreadyAvailable: c.alreadyAvailable,
                installed: c.installed,
                mayNotBeSupported: c.mayNotBeSupported,
                recommended: rec.contains(c.size),
                aspectMismatch: c.aspectMismatch
            )
        }
        return .ready(HiDPIDisplayAnalysis(
            displayID: displayID,
            key: key,
            nativeWidth: nw,
            nativeHeight: nh,
            aspectLabel: HiDPICandidates.aspectLabel(width: nw, height: nh),
            backingLimit: limit,
            offeredNow: snap.hidpi,
            installedSizes: ours,
            candidates: candidates,
            recommendedSelection: rec,
            unlockSelection: unlock
        ))
    }

    /// Bề ngang vùng vẽ lớn nhất coi là chạy được: lớn nhất trong số macOS đang cho chọn ở mọi màn hình thật,
    /// và không dưới mức chắc chắn của dòng chip (mọi Mac chip Apple chạy Pro Display XDR 6016×3384; Intel chạy 5K 5120).
    private func backingWidthLimit() -> Int {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        var maxW = 0
        if CGGetOnlineDisplayList(16, &ids, &count) == .success {
            for id in ids.prefix(Int(count)) where !VirtualDisplayManager.shared.isVirtual(id) {
                for m in HiDPIModeReader.allModes(id) { maxW = max(maxW, m.pixelWidth) }
            }
        }
        #if arch(arm64)
        let knownSafe = 6016
        #else
        let knownSafe = 5120
        #endif
        return max(maxW, knownSafe)
    }

    // MARK: Khởi tạo lại màn hình

    /// Chỉ tự tắt-bật khi còn ít nhất một màn hình thật khác vẫn sáng (không bao giờ làm tối màn hình duy nhất).
    func canAutoReinitialize(_ displayID: CGDirectDisplayID) -> Bool {
        guard Self.configureDisplayEnabled != nil,
              CGDisplayIsBuiltin(displayID) == 0,
              !VirtualDisplayManager.shared.isVirtual(displayID),
              CGDisplayIsActive(displayID) != 0,
              CGDisplayIsInMirrorSet(displayID) == 0 else { return false }
        return Self.activeDisplayIDs().contains { other in
            other != displayID
                && !VirtualDisplayManager.shared.isVirtual(other)
                && CGDisplayIsAsleep(other) == 0
                && CGDisplayMirrorsDisplay(other) != displayID
        }
    }

    private typealias ConfigureDisplayEnabledFn = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError

    /// API riêng của SkyLight, chỉ tra bằng dlsym (không nối cứng): app vẫn chạy nếu macOS bỏ hàm này.
    private static let configureDisplayEnabled: ConfigureDisplayEnabledFn? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        for name in ["CGSConfigureDisplayEnabled", "SLSConfigureDisplayEnabled"] {
            if let sym = dlsym(defaultHandle, name) {
                return unsafeBitCast(sym, to: ConfigureDisplayEnabledFn.self)
            }
        }
        return nil
    }()

    private static func setDisplayEnabled(_ displayID: CGDirectDisplayID, _ enabled: Bool) -> CGError {
        guard let fn = configureDisplayEnabled else { return .notImplemented }
        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success, let config else { return begin == .success ? .failure : begin }
        let err = fn(config, displayID, enabled)
        guard err == .success else {
            CGCancelDisplayConfiguration(config)
            return err
        }
        // Chỉ trong phiên đăng nhập: nếu có trục trặc, đăng xuất hoặc cắm lại cáp là màn hình về như cũ.
        return CGCompleteDisplayConfiguration(config, .forSession)
    }

    private static func activeDisplayIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func pause(_ seconds: Double) async {
        // `try?`: kể cả khi Task bị huỷ vẫn chạy tiếp ngay, nên bước bật lại màn hình luôn được thực hiện.
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func reinitialize(_ displayID: CGDirectDisplayID) async -> ReinitOutcome {
        guard canAutoReinitialize(displayID) else { return .notAllowed }
        let mainBefore = CGMainDisplayID()
        var origins: [CGDirectDisplayID: CGPoint] = [:]
        for id in Self.activeDisplayIDs() { origins[id] = CGDisplayBounds(id).origin }

        pendingReenableID = displayID
        defer { pendingReenableID = nil }
        let off = Self.setDisplayEnabled(displayID, false)
        await Self.pause(1.6)
        // Kể cả khi lệnh tắt báo lỗi, màn hình đã tối thì vẫn phải bật lại.
        guard off == .success || CGDisplayIsActive(displayID) == 0 else { return .couldNotDisable }

        var enabled = false
        for attempt in 0..<4 {
            if attempt > 0 { await Self.pause(0.8) }
            if Self.setDisplayEnabled(displayID, true) == .success {
                enabled = true
                break
            }
        }
        var back = false
        if enabled {
            for _ in 0..<24 {
                if CGDisplayIsActive(displayID) != 0 {
                    back = true
                    break
                }
                await Self.pause(0.35)
            }
            if !back {
                _ = Self.setDisplayEnabled(displayID, true)
                await Self.pause(1.0)
                back = CGDisplayIsActive(displayID) != 0
            }
        }
        guard back else { return .reenableFailed }
        Self.restoreArrangement(origins, mainBefore: mainBefore)
        return .done
    }

    /// Màn hình bật lại có thể làm đổi màn hình chính / vị trí: trả về như trước khi tắt.
    private static func restoreArrangement(_ origins: [CGDirectDisplayID: CGPoint], mainBefore: CGDirectDisplayID) {
        let active = Set(activeDisplayIDs())
        guard !active.contains(where: { CGDisplayIsInMirrorSet($0) != 0 }) else { return }
        let moved = origins.contains { id, p in active.contains(id) && CGDisplayBounds(id).origin != p }
        guard CGMainDisplayID() != mainBefore || moved else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        for (id, p) in origins where active.contains(id) {
            _ = CGConfigureDisplayOrigin(config, id, Int32(p.x.rounded()), Int32(p.y.rounded()))
        }
        if CGCompleteDisplayConfiguration(config, .forSession) != .success {
            // Chỉ là vị trí sắp xếp: người dùng tự kéo lại được trong Cài đặt hệ thống.
        }
    }

    // MARK: Cài / Gỡ / Kết nối lại

    // `busyKey` được đặt ngay (đồng bộ) trước khi tạo Task để hai cú bấm liên tiếp không chạy hai lệnh cùng lúc.

    func install(_ sizes: [HiDPISize], displayID: CGDirectDisplayID) {
        guard busyKey == nil, !sizes.isEmpty else { return }
        guard let key = DisplayOverrideKey(displayID: displayID) else {
            finish(.error, L("Không đọc được mã nhà sản xuất của màn hình này.", "Couldn't read this display's vendor and product IDs."), key: nil)
            return
        }
        busyKey = key
        Task {
            await performInstall(sizes, displayID: displayID, key: key)
            busyKey = nil
        }
    }

    func remove(_ key: DisplayOverrideKey) {
        guard busyKey == nil else { return }
        busyKey = key
        Task {
            await performRemove(key)
            busyKey = nil
        }
    }

    func reconnect(_ displayID: CGDirectDisplayID) {
        guard busyKey == nil, let key = DisplayOverrideKey(displayID: displayID) else { return }
        busyKey = key
        Task {
            await applyAndVerify(
                .reconnect,
                displayID: displayID,
                key: key,
                before: HiDPIModeReader.hidpiSizes(displayID),
                expectAdded: Set(installed[key]?.sizes ?? []),
                expectRemoved: []
            )
            busyKey = nil
        }
    }

    private func performInstall(_ sizes: [HiDPISize], displayID: CGDirectDisplayID, key: DisplayOverrideKey) async {
        let path = key.libraryPath
        let fileExists = FileManager.default.fileExists(atPath: path)
        let current = fileExists ? HiDPIOverrideFile.read(at: path) : nil
        if fileExists && current == nil {
            finish(.error, L("Tệp ghi đè sẵn có không đọc được nên Super Notch không đụng vào.",
                             "The existing override file couldn't be read, so Super Notch left it alone."), key: key)
            return
        }
        let alreadyOurs = current.map(HiDPIOverrideFile.hasMarker) ?? false
        // Tệp của công cụ khác (BetterDisplay…): giữ nguyên bản gốc để sao lưu sau khi ghi thành công.
        let foreignOriginal = (fileExists && !alreadyOurs) ? FileManager.default.contents(atPath: path) : nil
        let createdFile = !fileExists || ((current?[HiDPIOverrideFile.Marker.createdFile] as? Bool) ?? false)
        // Tệp do chính Super Notch tạo: dựng lại từ tệp của Apple (hoặc rỗng) thay vì từ tệp cũ, để bỏ các khoá
        // bản 1.2.0 từng ghi thêm (DisplayProductName ghim tên màn hình).
        let base = (createdFile ? nil : current) ?? HiDPIOverrideFile.read(at: key.systemPath) ?? [:]
        let previous = Set(HiDPIOverrideFile.ourSizes(in: current))
        let built = HiDPIOverrideFile.build(
            base: base,
            key: key,
            sizes: sizes,
            format: HiDPIEntryFormat.current,
            createdFile: createdFile
        )
        guard !built.added.isEmpty else {
            finish(.info, L("Các độ phân giải này đã có sẵn trong tệp ghi đè.", "These resolutions are already in the override file."), key: key)
            return
        }

        let before = HiDPIModeReader.hidpiSizes(displayID)
        setStatus(.working, L("Đang chờ mật khẩu quản trị…", "Waiting for the admin password…"), key: key)
        let outcome = await writePrivileged(built.dict, key: key)
        switch outcome {
        case .cancelled:
            finish(.info, L("Đã huỷ, chưa thay đổi gì.", "Cancelled, nothing changed."), key: key, announce: false)
            return
        case .failed(let msg):
            finish(.error, L("Không ghi được tệp ghi đè: \(msg)", "Couldn't write the override file: \(msg)"), key: key)
            return
        case .success:
            break
        }
        if let foreignOriginal { backupForeignFile(foreignOriginal, key: key) }
        reloadInstalled()
        revision += 1

        let added = Set(built.added)
        await applyAndVerify(
            .install,
            displayID: displayID,
            key: key,
            before: before,
            expectAdded: added,
            expectRemoved: previous.subtracting(added)
        )
    }

    private func performRemove(_ key: DisplayOverrideKey) async {
        guard let current = HiDPIOverrideFile.read(at: key.libraryPath), HiDPIOverrideFile.hasMarker(current) else {
            reloadInstalled()
            revision += 1
            finish(.info, L("Không còn độ phân giải nào của Super Notch để gỡ.", "There are no Super Notch resolutions left to remove."), key: key)
            return
        }
        let displayID = onlineDisplayID(for: key)
        let before = displayID.map(HiDPIModeReader.hidpiSizes) ?? []
        let ours = Set(HiDPIOverrideFile.ourSizes(in: current))

        setStatus(.working, L("Đang chờ mật khẩu quản trị…", "Waiting for the admin password…"), key: key)
        let outcome: HiDPIPrivilegedOutcome
        if (current[HiDPIOverrideFile.Marker.createdFile] as? Bool) == true {
            // Tệp hoàn toàn do Super Notch tạo: xoá hẳn (macOS quay về tệp của Apple trong /System nếu có).
            outcome = await runPrivileged(HiDPIPrivileged.removeCommand(key: key))
        } else {
            // Tệp có sẵn từ trước (BetterDisplay…): chỉ bỏ phần Super Notch đã thêm. Bản gốc vẫn còn trong thư mục sao lưu.
            outcome = await writePrivileged(HiDPIOverrideFile.stripped(current), key: key)
        }
        switch outcome {
        case .cancelled:
            finish(.info, L("Đã huỷ, chưa thay đổi gì.", "Cancelled, nothing changed."), key: key, announce: false)
            return
        case .failed(let msg):
            finish(.error, L("Không gỡ được: \(msg)", "Couldn't remove it: \(msg)"), key: key)
            return
        case .success:
            break
        }
        reloadInstalled()
        revision += 1

        guard let displayID else {
            finish(.success, L("Đã gỡ. Áp dụng khi màn hình được cắm lại.", "Removed. Takes effect the next time the display is plugged in."), key: key)
            return
        }
        await applyAndVerify(.remove, displayID: displayID, key: key, before: before, expectAdded: [], expectRemoved: ours)
    }

    /// Sau khi ghi tệp: xem macOS đã nạp chưa; chưa thì tự tắt-bật màn hình (nếu an toàn), rồi so danh sách HiDPI trước/sau.
    private func applyAndVerify(
        _ op: Operation,
        displayID: CGDirectDisplayID,
        key: DisplayOverrideKey,
        before: Set<HiDPISize>,
        expectAdded: Set<HiDPISize>,
        expectRemoved: Set<HiDPISize>
    ) async {
        let isBuiltin = CGDisplayIsBuiltin(displayID) != 0
        let selectedBefore = DisplayManager.shared.selectedDisplayID
        let serial = CGDisplaySerialNumber(displayID)
        var target = displayID

        func measure() -> (added: Int, removed: Int) {
            let now = HiDPIModeReader.hidpiSizes(target)
            return (expectAdded.intersection(now).subtracting(before).count,
                    expectRemoved.intersection(before).subtracting(now).count)
        }

        let wanted = expectAdded.subtracting(before).count + expectRemoved.intersection(before).count
        guard wanted > 0 || op == .reconnect else {
            finish(.success, L("Đã lưu tệp ghi đè.", "Override file saved."), key: key)
            return
        }

        var result = (added: 0, removed: 0)
        if op != .reconnect {
            setStatus(.working, L("Đã ghi tệp. Đang xem macOS đã nạp chưa…", "File written. Checking whether macOS has loaded it…"), key: key)
            await Self.pause(0.8)
            result = measure()
        }

        var reinit: ReinitOutcome?
        if result.added + result.removed == 0 && canAutoReinitialize(displayID) {
            setStatus(.working, L("Đang tắt rồi bật lại màn hình để macOS nạp…", "Turning the display off and on so macOS loads it…"), key: key)
            let r = await reinitialize(displayID)
            reinit = r
            if r == .done {
                target = resolveDisplayID(displayID, key: key, serial: serial)
                for _ in 0..<10 {
                    await Self.pause(0.5)
                    result = measure()
                    if result.added + result.removed > 0 { break }
                }
            }
        }

        DisplayManager.shared.refreshDisplays()
        if DisplayManager.shared.selectedDisplayID != selectedBefore,
           DisplayManager.shared.displays.contains(where: { $0.id == selectedBefore }) {
            DisplayManager.shared.selectedDisplayID = selectedBefore
        }
        revision += 1

        if result.added + result.removed > 0 {
            let addTarget = expectAdded.subtracting(before).count
            var text: String
            if result.added > 0 {
                text = result.added < addTarget
                    ? L("Đã thêm \(result.added)/\(addTarget) độ phân giải HiDPI (macOS bỏ qua phần còn lại)",
                        "Added \(result.added) of \(addTarget) HiDPI resolutions (macOS skipped the rest)")
                    : L("Đã thêm \(result.added) độ phân giải HiDPI mới", "Added \(result.added) new HiDPI resolutions")
                if result.removed > 0 {
                    text += L(", bỏ \(result.removed) độ phân giải cũ", ", removed \(result.removed) old ones")
                }
            } else {
                text = L("Đã gỡ \(result.removed) độ phân giải HiDPI của Super Notch", "Removed \(result.removed) Super Notch HiDPI resolutions")
            }
            finish(.success, text + ".", key: key)
            return
        }

        if reinit == .reenableFailed {
            finish(.error, L("Không bật lại được màn hình. Rút cáp màn hình ra rồi cắm lại.",
                             "Couldn't turn the display back on. Unplug the display cable and plug it back in."), key: key)
        } else if isBuiltin {
            finish(.warning, L("Đã lưu. Màn hình tích hợp cần khởi động lại máy để macOS nạp.",
                               "Saved. A built-in display needs a restart for macOS to load it."), key: key)
        } else if reinit == .done {
            finish(.warning, L("macOS chưa nạp. Rút cáp màn hình ra rồi cắm lại.",
                               "macOS hasn't loaded it yet. Unplug the display cable and plug it back in."), key: key)
        } else {
            finish(.warning, L("Đã lưu. Rút cáp màn hình ra rồi cắm lại để macOS nạp.",
                               "Saved. Unplug the display cable and plug it back in so macOS loads it."), key: key)
        }
    }

    // MARK: Ghi tệp

    private func writePrivileged(_ dict: [String: Any], key: DisplayOverrideKey) async -> HiDPIPrivilegedOutcome {
        let data: Data
        do {
            data = try HiDPIOverrideFile.serialize(dict)
        } catch {
            return .failed(error.localizedDescription)
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("SuperNotch-HiDPI-\(UUID().uuidString).plist")
        guard HiDPIPrivileged.isSafePath(tmp.path), HiDPIPrivileged.isSafePath(key.libraryPath) else {
            return .failed(L("Đường dẫn tạm không an toàn", "Unsafe temporary path"))
        }
        do {
            try data.write(to: tmp, options: .atomic)
        } catch {
            return .failed(error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: tmp) }
        return await runPrivileged(HiDPIPrivileged.installCommand(tempPath: tmp.path, key: key))
    }

    private func runPrivileged(_ command: String) async -> HiDPIPrivilegedOutcome {
        let prompt = L("Super Notch cần quyền quản trị để ghi tệp độ phân giải HiDPI cho màn hình.",
                       "Super Notch needs administrator rights to write the display's HiDPI resolution file.")
        return await Task.detached(priority: .userInitiated) {
            HiDPIPrivileged.run(shell: command, prompt: prompt)
        }.value
    }

    // MARK: Trạng thái

    func reloadInstalled() {
        var found: [DisplayOverrideKey: InstalledHiDPIOverride] = [:]
        let fm = FileManager.default
        let root = DisplayOverrideKey.libraryRoot
        let vendorPrefix = "DisplayVendorID-", productPrefix = "DisplayProductID-"
        for vendorDir in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where vendorDir.hasPrefix(vendorPrefix) {
            guard let v = UInt32(vendorDir.dropFirst(vendorPrefix.count), radix: 16) else { continue }
            for file in (try? fm.contentsOfDirectory(atPath: "\(root)/\(vendorDir)")) ?? [] where file.hasPrefix(productPrefix) {
                guard let p = UInt32(file.dropFirst(productPrefix.count), radix: 16) else { continue }
                let key = DisplayOverrideKey(vendor: v, product: p)
                // Chỉ tên đúng chuẩn macOS đọc (hex chữ thường, không số 0 đầu, không đuôi).
                guard key.libraryPath == "\(root)/\(vendorDir)/\(file)",
                      let dict = HiDPIOverrideFile.read(at: key.libraryPath),
                      HiDPIOverrideFile.hasMarker(dict) else { continue }
                let name = (dict["DisplayProductName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? key.id
                found[key] = InstalledHiDPIOverride(
                    key: key,
                    displayName: name,
                    sizes: HiDPIOverrideFile.ourSizes(in: dict),
                    createdFile: (dict[HiDPIOverrideFile.Marker.createdFile] as? Bool) ?? false,
                    format: dict[HiDPIOverrideFile.Marker.format] as? String
                )
            }
        }
        if found != installed { installed = found }
        syncLocalState()
    }

    private func setStatus(_ kind: Status.Kind, _ text: String, key: DisplayOverrideKey?) {
        status = Status(kind: kind, text: text, key: key)
    }

    /// Kết quả cuối: hiện trong trình sửa / Cài đặt, và thành thông báo nhỏ nếu tai thỏ đang thu lại (hộp mật khẩu làm tai thỏ đóng).
    private func finish(_ kind: Status.Kind, _ text: String, key: DisplayOverrideKey?, announce: Bool = true) {
        setStatus(kind, text, key: key)
        guard announce, let model = AppDelegate.shared?.model, !model.expanded else { return }
        let symbol: String
        switch kind {
        case .success: symbol = "checkmark.circle.fill"
        case .error: symbol = "exclamationmark.triangle.fill"
        default: symbol = "display"
        }
        model.showTransient(.message(symbol: symbol, title: L("HiDPI màn hình", "Display HiDPI"), detail: text), seconds: 5)
    }

    private func onlineDisplayIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private func onlineDisplayID(for key: DisplayOverrideKey) -> CGDirectDisplayID? {
        let matches = onlineDisplayIDs().filter { DisplayOverrideKey(displayID: $0) == key }
        return matches.first(where: { CGDisplayIsActive($0) != 0 }) ?? matches.first
    }

    /// Mã màn hình thường giữ nguyên sau khi bật lại; nếu đổi thì tìm lại theo mã hãng + sản phẩm + số sê-ri.
    private func resolveDisplayID(_ original: CGDirectDisplayID, key: DisplayOverrideKey, serial: UInt32) -> CGDirectDisplayID {
        if CGDisplayIsOnline(original) != 0 { return original }
        return onlineDisplayIDs().first { DisplayOverrideKey(displayID: $0) == key && CGDisplaySerialNumber($0) == serial } ?? original
    }

    // MARK: Sao lưu & trạng thái cục bộ (~/Library/Application Support/SuperNotch/DisplayOverrides)

    private struct LocalRecord: Codable {
        var displayName: String
        var sizes: [String]
        var updatedAt: Date
        var backups: [String]
    }

    private static func supportDir() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("SuperNotch/DisplayOverrides", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func loadLocalState() -> [String: LocalRecord] {
        guard let url = supportDir()?.appendingPathComponent("installed.json"),
              let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode([String: LocalRecord].self, from: data) else { return [:] }
        return state
    }

    private func saveLocalState() {
        guard let url = Self.supportDir()?.appendingPathComponent("installed.json"),
              let data = try? JSONEncoder().encode(localState) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Đồng bộ ghi chép cục bộ với tệp thật trên đĩa (tệp trong /Library là nguồn đúng).
    private func syncLocalState() {
        var next: [String: LocalRecord] = [:]
        for (key, rec) in installed {
            let sizes = rec.sizes.map(\.key)
            var r = localState[key.id] ?? LocalRecord(displayName: rec.displayName, sizes: sizes, updatedAt: Date(), backups: [])
            if r.sizes != sizes {
                r.sizes = sizes
                r.updatedAt = Date()
            }
            r.displayName = rec.displayName
            next[key.id] = r
        }
        // Giữ danh sách bản sao lưu của màn hình đã gỡ để còn khôi phục tay được.
        for (id, rec) in localState where next[id] == nil && !rec.backups.isEmpty {
            next[id] = LocalRecord(displayName: rec.displayName, sizes: [], updatedAt: rec.updatedAt, backups: rec.backups)
        }
        let changed = next.keys.sorted() != localState.keys.sorted()
            || next.contains { id, r in localState[id]?.sizes != r.sizes }
        localState = next
        if changed { saveLocalState() }
    }

    private func backupForeignFile(_ raw: Data, key: DisplayOverrideKey) {
        guard let dir = Self.supportDir() else { return }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(key.vendorFolder)-\(key.productFile)-\(fmt.string(from: Date())).plist"
        do {
            try raw.write(to: dir.appendingPathComponent(name), options: .atomic)
        } catch {
            return
        }
        var r = localState[key.id] ?? LocalRecord(displayName: key.id, sizes: [], updatedAt: Date(), backups: [])
        r.backups.append(name)
        localState[key.id] = r
        saveLocalState()
    }
}
