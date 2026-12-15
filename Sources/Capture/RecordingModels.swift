// Super Notch — Mô hình dữ liệu & Cài đặt cho Quay màn hình (Giai đoạn 3).

import AppKit
import AVFoundation
import CoreGraphics
import SwiftUI

enum RecordingTargetMode: String, CaseIterable, Identifiable {
    case fullScreen
    case region
    case window

    var id: String { rawValue }
}

enum RecordingCodec: String, CaseIterable, Identifiable {
    case h264
    case hevc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .h264: return "H.264 (MP4)"
        case .hevc: return "HEVC / H.265"
        }
    }

    var shortTitle: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        }
    }

    var avCodec: AVVideoCodecType {
        switch self {
        case .h264: return .h264
        case .hevc: return .hevc
        }
    }
}

enum RecordingFPS: Int, CaseIterable, Identifiable {
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }

    var title: String { "\(rawValue) fps" }
}

enum WebcamSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return L("Nhỏ", "Small")
        case .medium: return L("Vừa", "Medium")
        case .large: return L("Lớn", "Large")
        }
    }

    var diameter: CGFloat {
        switch self {
        case .small: return 140
        case .medium: return 188
        case .large: return 236
        }
    }

    var next: WebcamSize {
        switch self {
        case .small: return .medium
        case .medium: return .large
        case .large: return .small
        }
    }
}

enum WebcamShape: String, CaseIterable, Identifiable {
    case circle
    case roundedRect

    var id: String { rawValue }

    var title: String {
        switch self {
        case .circle: return L("Hình tròn", "Circle")
        case .roundedRect: return L("Bo góc", "Rounded")
        }
    }

    var toggled: WebcamShape {
        self == .circle ? .roundedRect : .circle
    }
}

enum RecordingState: Equatable {
    case idle
    case countdown(Int)
    case preparing
    case recording
    case paused
    case finalizing
}

struct RecordedVideo: Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    let url: URL
    let duration: TimeInterval
    let pixelSize: CGSize
    let fileSizeBytes: Int64
    let thumbnail: NSImage?
    let clickEvents: [RecordingClickEvent]

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        url: URL,
        duration: TimeInterval,
        pixelSize: CGSize,
        fileSizeBytes: Int64,
        thumbnail: NSImage?,
        clickEvents: [RecordingClickEvent] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.url = url
        self.duration = duration
        self.pixelSize = pixelSize
        self.fileSizeBytes = fileSizeBytes
        self.thumbnail = thumbnail
        self.clickEvents = clickEvents
    }

    static func == (lhs: RecordedVideo, rhs: RecordedVideo) -> Bool {
        lhs.id == rhs.id
            && lhs.url == rhs.url
            && lhs.duration == rhs.duration
            && lhs.pixelSize == rhs.pixelSize
            && lhs.fileSizeBytes == rhs.fileSizeBytes
    }

    var formattedDuration: String {
        let total = max(0, Int(duration.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }

    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, fileSizeBytes), countStyle: .file)
    }
}

@MainActor
final class RecordingSettings: ObservableObject {
    static let shared = RecordingSettings()
    private let d = UserDefaults.standard

    @Published var saveDirectoryPath: String {
        didSet { d.set(saveDirectoryPath, forKey: "record.saveDir") }
    }
    @Published var fps: RecordingFPS {
        didSet { d.set(fps.rawValue, forKey: "record.fps") }
    }
    @Published var codec: RecordingCodec {
        didSet { d.set(codec.rawValue, forKey: "record.codec") }
    }
    @Published var captureSystemAudio: Bool {
        didSet { d.set(captureSystemAudio, forKey: "record.sysAudio") }
    }
    @Published var captureMicrophone: Bool {
        didSet { d.set(captureMicrophone, forKey: "record.mic") }
    }
    @Published var showCursor: Bool {
        didSet { d.set(showCursor, forKey: "record.showCursor") }
    }
    @Published var countdownSeconds: Int {
        didSet { d.set(countdownSeconds, forKey: "record.countdown") }
    }
    @Published var showWebcam: Bool {
        didSet { d.set(showWebcam, forKey: "record.webcam") }
    }
    @Published var webcamSize: WebcamSize {
        didSet { d.set(webcamSize.rawValue, forKey: "record.webcamSize") }
    }
    @Published var webcamShape: WebcamShape {
        didSet { d.set(webcamShape.rawValue, forKey: "record.webcamShape") }
    }
    @Published var showClickHighlight: Bool {
        didSet { d.set(showClickHighlight, forKey: "record.clicks") }
    }
    @Published var showKeystrokes: Bool {
        didSet { d.set(showKeystrokes, forKey: "record.keys") }
    }
    @Published var autoAddToShelf: Bool {
        didSet { d.set(autoAddToShelf, forKey: "record.autoShelf") }
    }
    @Published var openEditorAfterStop: Bool {
        didSet { d.set(openEditorAfterStop, forKey: "record.openEditor") }
    }

    private init() {
        let fallbackDir = CaptureSettings.shared.saveDirectoryURL.path
        saveDirectoryPath = d.string(forKey: "record.saveDir") ?? fallbackDir
        fps = RecordingFPS(rawValue: d.object(forKey: "record.fps") as? Int ?? 60) ?? .fps60
        codec = RecordingCodec(rawValue: d.string(forKey: "record.codec") ?? "") ?? .h264
        captureSystemAudio = d.object(forKey: "record.sysAudio") as? Bool ?? true
        captureMicrophone = d.object(forKey: "record.mic") as? Bool ?? false
        showCursor = d.object(forKey: "record.showCursor") as? Bool ?? true
        let storedCD = d.object(forKey: "record.countdown") as? Int ?? 3
        countdownSeconds = [0, 3, 5].contains(storedCD) ? storedCD : 3
        showWebcam = d.object(forKey: "record.webcam") as? Bool ?? false
        webcamSize = WebcamSize(rawValue: d.string(forKey: "record.webcamSize") ?? "") ?? .medium
        webcamShape = WebcamShape(rawValue: d.string(forKey: "record.webcamShape") ?? "") ?? .circle
        showClickHighlight = d.object(forKey: "record.clicks") as? Bool ?? true
        showKeystrokes = d.object(forKey: "record.keys") as? Bool ?? false
        autoAddToShelf = d.object(forKey: "record.autoShelf") as? Bool ?? true
        openEditorAfterStop = d.object(forKey: "record.openEditor") as? Bool ?? false
    }

    var saveDirectoryURL: URL {
        let expanded = (saveDirectoryPath as NSString).expandingTildeInPath
        if !expanded.isEmpty {
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return CaptureSettings.shared.saveDirectoryURL
    }
}
