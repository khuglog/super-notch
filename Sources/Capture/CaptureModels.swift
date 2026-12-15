// Super Notch — Mô hình dữ liệu & Cài đặt cho Chụp màn hình nâng cao & Trình chỉnh sửa.

import AppKit
import CoreFoundation
import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers

enum CaptureMode: String, CaseIterable, Identifiable {
    case region
    case scroll
    case window
    case fullScreen
    case ocr
    case pinRegion

    var id: String { rawValue }
}

enum CaptureFormat: String, CaseIterable, Identifiable {
    case png
    case jpg
    case heic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .png: return "PNG"
        case .jpg: return "JPG"
        case .heic: return "HEIC"
        }
    }

    var fileExtension: String { rawValue }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .heic: return .heic
        }
    }
}

@MainActor
final class CaptureSettings: ObservableObject {
    static let shared = CaptureSettings()
    private let d = UserDefaults.standard
    private var isSyncingSystem = false

    @Published var syncWithSystemScreenshots: Bool {
        didSet {
            d.set(syncWithSystemScreenshots, forKey: "capture.syncSystem")
            if syncWithSystemScreenshots {
                syncFromSystemPreferences()
            }
            SystemScreenshotWatcher.shared.updateEnabled(syncWithSystemScreenshots)
        }
    }
    @Published var saveDirectoryPath: String {
        didSet {
            d.set(saveDirectoryPath, forKey: "capture.saveDir")
            if !isSyncingSystem && syncWithSystemScreenshots {
                syncToSystemPreferences()
            }
        }
    }
    @Published var imageFormat: CaptureFormat {
        didSet {
            d.set(imageFormat.rawValue, forKey: "capture.format")
            if !isSyncingSystem && syncWithSystemScreenshots {
                syncToSystemPreferences()
            }
        }
    }
    @Published var includeCursor: Bool {
        didSet { d.set(includeCursor, forKey: "capture.includeCursor") }
    }
    @Published var windowShadow: Bool {
        didSet {
            d.set(windowShadow, forKey: "capture.windowShadow")
            if !isSyncingSystem && syncWithSystemScreenshots {
                syncToSystemPreferences()
            }
        }
    }
    @Published var autoCopyToClipboard: Bool {
        didSet { d.set(autoCopyToClipboard, forKey: "capture.autoCopy") }
    }
    @Published var autoAddToShelf: Bool {
        didSet { d.set(autoAddToShelf, forKey: "capture.autoShelf") }
    }
    @Published var openEditorDirectly: Bool {
        didSet { d.set(openEditorDirectly, forKey: "capture.openEditor") }
    }
    @Published var delaySeconds: Int {
        didSet { d.set(delaySeconds, forKey: "capture.delaySeconds") }
    }
    @Published var playShutterSound: Bool {
        didSet { d.set(playShutterSound, forKey: "capture.shutterSound") }
    }

    private init() {
        let defaultDesktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Desktop")
        let syncEnabled = d.object(forKey: "capture.syncSystem") as? Bool ?? true
        let sys = syncEnabled ? Self.readSystemPreferences() : (directoryPath: defaultDesktop, format: nil, windowShadow: true)

        syncWithSystemScreenshots = syncEnabled
        saveDirectoryPath = syncEnabled ? sys.directoryPath : (d.string(forKey: "capture.saveDir") ?? defaultDesktop)
        imageFormat = (syncEnabled ? sys.format : nil) ?? CaptureFormat(rawValue: d.string(forKey: "capture.format") ?? "") ?? .png
        includeCursor = d.object(forKey: "capture.includeCursor") as? Bool ?? false
        windowShadow = syncEnabled ? sys.windowShadow : (d.object(forKey: "capture.windowShadow") as? Bool ?? true)
        autoCopyToClipboard = d.object(forKey: "capture.autoCopy") as? Bool ?? true
        autoAddToShelf = d.object(forKey: "capture.autoShelf") as? Bool ?? true
        openEditorDirectly = d.object(forKey: "capture.openEditor") as? Bool ?? false
        let storedDelay = d.object(forKey: "capture.delaySeconds") as? Int ?? 0
        delaySeconds = [0, 3, 5].contains(storedDelay) ? storedDelay : 0
        playShutterSound = d.object(forKey: "capture.shutterSound") as? Bool ?? true
    }

    nonisolated static func readSystemPreferences() -> (directoryPath: String, format: CaptureFormat?, windowShadow: Bool) {
        let defaultDesktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Desktop")
        let suite = UserDefaults(suiteName: "com.apple.screencapture")
        let rawLoc = suite?.string(forKey: "location")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expandedLoc = rawLoc.isEmpty ? defaultDesktop : (rawLoc as NSString).expandingTildeInPath
        let rawType = suite?.string(forKey: "type")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fmt: CaptureFormat? = {
            switch rawType {
            case "png": return .png
            case "jpg", "jpeg": return .jpg
            case "heic": return .heic
            default: return nil
            }
        }()
        let disableShadow = suite?.object(forKey: "disable-shadow") as? Bool ?? false
        return (expandedLoc, fmt, !disableShadow)
    }

    nonisolated static func systemScreenshotNamePrefix() -> String? {
        UserDefaults(suiteName: "com.apple.screencapture")?
            .string(forKey: "name")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func syncFromSystemPreferences() {
        guard syncWithSystemScreenshots else { return }
        isSyncingSystem = true
        defer { isSyncingSystem = false }

        let sys = Self.readSystemPreferences()
        if saveDirectoryPath != sys.directoryPath {
            saveDirectoryPath = sys.directoryPath
        }
        if let sysFormat = sys.format, imageFormat != sysFormat {
            imageFormat = sysFormat
        }
        if windowShadow != sys.windowShadow {
            windowShadow = sys.windowShadow
        }
        SystemScreenshotWatcher.shared.reloadWatchedDirectories()
    }

    func syncToSystemPreferences() {
        guard syncWithSystemScreenshots && !isSyncingSystem else { return }
        let domain = "com.apple.screencapture" as CFString
        CFPreferencesSetAppValue("location" as CFString, saveDirectoryURL.path as CFString, domain)
        CFPreferencesSetAppValue("type" as CFString, imageFormat.rawValue as CFString, domain)
        CFPreferencesSetAppValue("disable-shadow" as CFString, (!windowShadow) as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
        SystemScreenshotWatcher.shared.reloadWatchedDirectories()
    }

    var saveDirectoryURL: URL {
        let expanded = (saveDirectoryPath as NSString).expandingTildeInPath
        if !expanded.isEmpty {
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Desktop", isDirectory: true)
    }
}

struct CapturedScreenshot: Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    var image: NSImage
    var savedURL: URL?
    var pixelSize: CGSize
    var revision: Int

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        image: NSImage,
        savedURL: URL? = nil,
        pixelSize: CGSize,
        revision: Int = 0
    ) {
        self.id = id
        self.createdAt = createdAt
        self.image = image
        self.savedURL = savedURL
        self.pixelSize = pixelSize
        self.revision = revision
    }

    static func == (lhs: CapturedScreenshot, rhs: CapturedScreenshot) -> Bool {
        lhs.id == rhs.id && lhs.revision == rhs.revision && lhs.savedURL == rhs.savedURL
    }
}

enum OverlayActionMode: String, CaseIterable, Identifiable {
    case capture
    case ocr
    case translate
    case annotate

    var id: String { rawValue }

    var digit: Int {
        switch self {
        case .capture: return 1
        case .ocr: return 2
        case .translate: return 3
        case .annotate: return 4
        }
    }

    var title: String {
        switch self {
        case .capture: return L("Chụp", "Capture")
        case .ocr: return "OCR"
        case .translate: return L("Dịch", "Translate")
        case .annotate: return L("Chú thích", "Annotate")
        }
    }

    var next: OverlayActionMode {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

enum BlurStyle: String, CaseIterable, Identifiable {
    case pixelate
    case gaussian
    case blackout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pixelate: return L("Ô vuông", "Pixelate")
        case .gaussian: return L("Mờ mịn", "Gaussian")
        case .blackout: return L("Che đen", "Blackout")
        }
    }

    var symbol: String {
        switch self {
        case .pixelate: return "square.grid.3x3.fill"
        case .gaussian: return "drop.halffull"
        case .blackout: return "rectangle.fill"
        }
    }
}

enum CaptureSelectionResult {
    case region(displayID: CGDirectDisplayID, appKitRect: CGRect, scale: CGFloat, actionOverride: OverlayActionMode? = nil)
    case window(windowID: CGWindowID, frame: CGRect, scale: CGFloat, actionOverride: OverlayActionMode? = nil)
    case cancelled
}

// MARK: - Mô hình Vector cho Trình chỉnh sửa

enum AnnotationTool: String, CaseIterable, Identifiable {
    case select
    case arrow
    case rectangle
    case ellipse
    case line
    case freehand
    case highlighter
    case text
    case counter
    case blur
    case spotlight
    case crop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return L("Chọn", "Select")
        case .arrow: return L("Mũi tên", "Arrow")
        case .rectangle: return L("Khung", "Rect")
        case .ellipse: return L("Elip", "Ellipse")
        case .line: return L("Đường thẳng", "Line")
        case .freehand: return L("Bút vẽ", "Draw")
        case .highlighter: return L("Dạ quang", "Highlight")
        case .text: return L("Chữ", "Text")
        case .counter: return L("Số bước", "Steps")
        case .blur: return L("Làm mờ", "Blur")
        case .spotlight: return L("Tiêu điểm", "Spotlight")
        case .crop: return L("Cắt ảnh", "Crop")
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .freehand: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle.fill"
        case .blur: return "drop.halffull"
        case .spotlight: return "sun.max.fill"
        case .crop: return "crop"
        }
    }

    var isResizable: Bool {
        switch self {
        case .arrow, .line, .rectangle, .ellipse, .blur, .spotlight: return true
        case .select, .freehand, .highlighter, .text, .counter, .crop: return false
        }
    }

    var shortcutKey: String {
        switch self {
        case .select: return "V"
        case .arrow: return "A"
        case .rectangle: return "R"
        case .ellipse: return "O"
        case .line: return "L"
        case .freehand: return "P"
        case .highlighter: return "H"
        case .text: return "T"
        case .counter: return "N"
        case .blur: return "B"
        case .spotlight: return "S"
        case .crop: return "C"
        }
    }

    static func from(keyChar: String) -> AnnotationTool? {
        let up = keyChar.uppercased()
        return allCases.first { $0.shortcutKey == up }
    }
}

struct RGBAColor: Equatable {
    var r: CGFloat
    var g: CGFloat
    var b: CGFloat
    var a: CGFloat

    init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b, opacity: a)
    }

    var isLight: Bool {
        (0.299 * r + 0.587 * g + 0.114 * b) > 0.62
    }

    static let palette: [RGBAColor] = [
        RGBAColor(r: 1.00, g: 0.24, b: 0.22), // Red
        RGBAColor(r: 1.00, g: 0.56, b: 0.12), // Orange
        RGBAColor(r: 1.00, g: 0.84, b: 0.10), // Yellow
        RGBAColor(r: 0.20, g: 0.82, b: 0.42), // Green
        RGBAColor(r: 0.20, g: 0.78, b: 0.96), // Cyan
        RGBAColor(r: 0.22, g: 0.48, b: 1.00), // Blue
        RGBAColor(r: 0.68, g: 0.36, b: 1.00), // Purple
        RGBAColor(r: 1.00, g: 1.00, b: 1.00), // White
        RGBAColor(r: 0.10, g: 0.10, b: 0.12), // Black
    ]
}

struct AnnotationItem: Identifiable, Equatable {
    var id: UUID = UUID()
    var tool: AnnotationTool
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var color: RGBAColor
    var lineWidth: CGFloat
    var filled: Bool = false
    var text: String = ""
    var fontSize: CGFloat = 28
    var counterValue: Int = 1
    var pixelate: Bool = true
    var blurStyle: BlurStyle = .pixelate

    var normalizedRect: CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    mutating func offsetBy(dx: CGFloat, dy: CGFloat) {
        start.x += dx
        start.y += dy
        end.x += dx
        end.y += dy
        if !points.isEmpty {
            points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
    }
}

enum BeautifyAspect: String, CaseIterable, Identifiable {
    case auto
    case ratio16x9
    case ratio4x3
    case ratio1x1

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return L("Tự động", "Auto")
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        case .ratio1x1: return "1:1"
        }
    }

    var ratio: CGFloat? {
        switch self {
        case .auto: return nil
        case .ratio16x9: return 16.0 / 9.0
        case .ratio4x3: return 4.0 / 3.0
        case .ratio1x1: return 1.0
        }
    }
}

struct BeautifyStyle: Equatable {
    var enabled: Bool = false
    var presetIndex: Int = 0
    var padding: CGFloat = 56
    var cornerRadius: CGFloat = 18
    var shadowRadius: CGFloat = 24
    var aspect: BeautifyAspect = .auto

    static let presets: [(name: String, topLeft: RGBAColor, bottomRight: RGBAColor)] = [
        (L("Hoàng hôn", "Sunset"), RGBAColor(r: 1.0, g: 0.42, b: 0.36), RGBAColor(r: 0.98, g: 0.72, b: 0.30)),
        (L("Đại dương", "Ocean"), RGBAColor(r: 0.14, g: 0.52, b: 0.96), RGBAColor(r: 0.16, g: 0.84, b: 0.82)),
        (L("Cực quang", "Aurora"), RGBAColor(r: 0.18, g: 0.84, b: 0.62), RGBAColor(r: 0.25, g: 0.45, b: 0.96)),
        (L("Chàm tím", "Indigo"), RGBAColor(r: 0.42, g: 0.28, b: 0.96), RGBAColor(r: 0.92, g: 0.34, b: 0.68)),
        (L("Ngọc lục", "Emerald"), RGBAColor(r: 0.10, g: 0.28, b: 0.24), RGBAColor(r: 0.22, g: 0.66, b: 0.50)),
        (L("Giấy sáng", "Clean"), RGBAColor(r: 0.94, g: 0.95, b: 0.97), RGBAColor(r: 0.84, g: 0.87, b: 0.92)),
    ]
}
