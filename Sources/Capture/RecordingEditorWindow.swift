// Super Notch — Trình xem trước, cắt đầu cuối (Trim) & xuất MP4 / GIF động (Giai đoạn 3).

import AppKit
@preconcurrency import AVFoundation
import CoreMedia
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Player View

private final class PlayerLayerHostNSView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

private struct PlayerLayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerHostNSView {
        let v = PlayerLayerHostNSView()
        v.playerLayer.player = player
        return v
    }

    func updateNSView(_ nsView: PlayerLayerHostNSView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
    }
}

// MARK: - State & Export Logic

@MainActor
final class RecordingEditorState: ObservableObject {
    @Published var video: RecordedVideo
    @Published var duration: TimeInterval
    @Published var currentTime: TimeInterval = 0
    @Published var trimStart: TimeInterval = 0
    @Published var trimEnd: TimeInterval
    @Published var isPlaying = false
    @Published var thumbnails: [NSImage] = []
    @Published var isExporting = false
    @Published var exportProgress: Double = 0
    @Published var statusMessage: String?
    @Published var gifFPS: Int = 15
    @Published var gifMaxWidth: Int = 960
    @Published var editStyle = VideoEditStyle() {
        didSet {
            if oldValue != editStyle {
                schedulePreviewCompositionUpdate()
            }
        }
    }

    let player: AVPlayer
    private let asset: AVURLAsset
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusClearWork: DispatchWorkItem?
    private var exportTask: Task<Void, Never>?
    private var thumbnailTask: Task<Void, Never>?
    private var compositionTask: Task<Void, Never>?
    private weak var activeExportSession: AVAssetExportSession?
    private var finished = false
    var onClose: (() -> Void)?

    init(video: RecordedVideo) {
        self.video = video
        let dur = max(0.1, video.duration)
        self.duration = dur
        self.trimEnd = dur
        self.asset = AVURLAsset(url: video.url)
        let item = AVPlayerItem(asset: self.asset)
        self.player = AVPlayer(playerItem: item)
        self.player.actionAtItemEnd = .pause

        installObservers()
        loadMetadataAndThumbnails()
    }

    func tearDown() {
        guard !finished else { return }
        finished = true
        player.pause()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        compositionTask?.cancel()
        compositionTask = nil
        exportTask?.cancel()
        exportTask = nil
        activeExportSession?.cancelExport()
        activeExportSession = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        statusClearWork?.cancel()
    }

    var selectedDuration: TimeInterval {
        max(0, trimEnd - trimStart)
    }

    var hasTrimChanges: Bool {
        trimStart > 0.05 || (duration - trimEnd) > 0.05
    }

    private func schedulePreviewCompositionUpdate() {
        compositionTask?.cancel()
        let style = editStyle
        let clicks = video.clickEvents
        let sourceAsset = asset
        if !style.isActive {
            player.currentItem?.videoComposition = nil
            if !isPlaying {
                let cur = player.currentTime()
                player.seek(to: cur, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            return
        }
        compositionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let comp = try? await VideoCompositionBuilder.build(asset: sourceAsset, clicks: clicks, style: style)
            guard !Task.isCancelled, let self, !self.finished else { return }
            self.player.currentItem?.videoComposition = comp
            if !self.isPlaying {
                let cur = self.player.currentTime()
                _ = await self.player.seek(to: cur, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if currentTime >= trimEnd - 0.05 || currentTime < trimStart {
                seek(to: trimStart, autoplay: true)
            } else {
                player.play()
                isPlaying = true
            }
        }
    }

    func seek(to seconds: TimeInterval, autoplay: Bool = false) {
        let clamped = min(max(0, seconds), duration)
        currentTime = clamped
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] ok in
            Task { @MainActor [weak self] in
                guard let self, !self.finished, ok else { return }
                if autoplay {
                    self.player.play()
                    self.isPlaying = true
                }
            }
        }
    }

    func copyFile() {
        ScreenRecorderEngine.shared.copyVideoToClipboard(video)
        flash(L("Đã chép tệp video", "Copied video file"))
    }

    func addToShelf() {
        ScreenRecorderEngine.shared.addToShelf(video)
        flash(L("Đã thêm vào Kệ file", "Added to Shelf"))
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([video.url])
    }

    func trashVideo() {
        tearDown()
        ScreenRecorderEngine.shared.deleteVideo(video)
        onClose?()
    }

    func exportMP4(saveAs: Bool) {
        guard !isExporting else { return }
        let destURL: URL
        if saveAs {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.mpeg4Movie]
            panel.canCreateDirectories = true
            panel.directoryURL = video.url.deletingLastPathComponent()
            let stem = video.url.deletingPathExtension().lastPathComponent
            panel.nameFieldStringValue = hasTrimChanges ? "\(stem) (Trim).mp4" : "\(stem).mp4"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destURL = url
        } else {
            let dir = video.url.deletingLastPathComponent()
            let stem = video.url.deletingPathExtension().lastPathComponent
            let baseName = stem.hasSuffix(" (Trim)") ? stem : "\(stem) (Trim)"
            destURL = CaptureCoords.uniqueFileURL(in: dir, baseName: baseName, ext: "mp4")
        }

        let overwritingExisting = destURL.standardizedFileURL == video.url.standardizedFileURL
            || FileManager.default.fileExists(atPath: destURL.path)
        let workingURL = overwritingExisting
            ? destURL.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)-\(destURL.lastPathComponent)")
            : destURL
        if FileManager.default.fileExists(atPath: workingURL.path) {
            try? FileManager.default.removeItem(at: workingURL)
        }

        let style = editStyle
        let clicks = video.clickEvents
        let sourceAsset = asset
        let start = trimStart
        let end = max(start + 0.1, trimEnd)

        isExporting = true
        exportProgress = 0
        exportTask?.cancel()
        exportTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let comp = style.isActive
                ? (try? await VideoCompositionBuilder.build(asset: sourceAsset, clicks: clicks, style: style))
                : nil
            guard !Task.isCancelled else {
                self.isExporting = false
                return
            }

            guard let session = AVAssetExportSession(asset: sourceAsset, presetName: AVAssetExportPresetHighestQuality) else {
                self.isExporting = false
                self.flash(L("Không khởi tạo được bộ xuất MP4", "Cannot start MP4 export"))
                return
            }
            session.outputURL = workingURL
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                end: CMTime(seconds: end, preferredTimescale: 600)
            )
            if let comp {
                session.videoComposition = comp
            }

            self.activeExportSession = session
            final class ExportBox: @unchecked Sendable {
                let session: AVAssetExportSession
                init(_ session: AVAssetExportSession) { self.session = session }
            }
            let box = ExportBox(session)

            let poll = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    self?.exportProgress = Double(box.session.progress)
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                box.session.exportAsynchronously {
                    cont.resume()
                }
            }
            poll.cancel()
            guard !self.finished else {
                try? FileManager.default.removeItem(at: workingURL)
                return
            }
            self.activeExportSession = nil
            self.exportTask = nil
            self.isExporting = false
            self.exportProgress = 1
            if box.session.status == .completed {
                if overwritingExisting {
                    do {
                        _ = try FileManager.default.replaceItemAt(destURL, withItemAt: workingURL)
                    } catch {
                        try? FileManager.default.removeItem(at: workingURL)
                        self.flash(error.localizedDescription)
                        return
                    }
                }
                ScreenRecorderEngine.shared.registerSavedVideo(at: destURL)
                self.flash(L("Đã xuất \(destURL.lastPathComponent)", "Exported \(destURL.lastPathComponent)"))
            } else {
                try? FileManager.default.removeItem(at: workingURL)
                if box.session.status != .cancelled {
                    self.flash(box.session.error?.localizedDescription ?? L("Xuất MP4 thất bại", "MP4 export failed"))
                }
            }
        }
    }

    func exportGIF(saveAs: Bool) {
        guard !isExporting else { return }
        let destURL: URL
        if saveAs {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.gif]
            panel.canCreateDirectories = true
            panel.directoryURL = video.url.deletingLastPathComponent()
            let stem = video.url.deletingPathExtension().lastPathComponent
            panel.nameFieldStringValue = "\(stem).gif"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destURL = url
        } else {
            let dir = video.url.deletingLastPathComponent()
            let stem = video.url.deletingPathExtension().lastPathComponent
            destURL = CaptureCoords.uniqueFileURL(in: dir, baseName: stem, ext: "gif")
        }

        let start = trimStart
        let end = max(start + 0.1, trimEnd)
        let targetFPS = gifFPS
        let maxDim = CGFloat(gifMaxWidth)
        let sourceAsset = asset
        let style = editStyle
        let clicks = video.clickEvents

        isExporting = true
        exportProgress = 0
        let reportProgress: @Sendable (Double) -> Void = { [weak self] progress in
            Task { @MainActor in
                self?.exportProgress = progress
            }
        }

        exportTask?.cancel()
        exportTask = Task { @MainActor [weak self] in
            let ok = await Task.detached(priority: .userInitiated) {
                let comp = style.isActive
                    ? (try? await VideoCompositionBuilder.build(asset: sourceAsset, clicks: clicks, style: style))
                    : nil
                return await Self.renderGIF(
                    asset: sourceAsset,
                    videoComposition: comp,
                    destination: destURL,
                    startTime: start,
                    endTime: end,
                    fps: targetFPS,
                    maxDimension: maxDim,
                    onProgress: reportProgress
                )
            }.value

            guard let self else {
                if !ok { try? FileManager.default.removeItem(at: destURL) }
                return
            }
            self.exportTask = nil
            self.isExporting = false
            if ok {
                if RecordingSettings.shared.autoAddToShelf && FeatureCenter.shared.isEnabled(.shelf) {
                    AppDelegate.shared?.model.addToShelf([destURL])
                }
                self.flash(L("Đã xuất \(destURL.lastPathComponent)", "Exported \(destURL.lastPathComponent)"))
            } else {
                try? FileManager.default.removeItem(at: destURL)
                self.flash(L("Xuất GIF thất bại", "GIF export failed"))
            }
        }
    }

    private nonisolated static func renderGIF(
        asset: AVURLAsset,
        videoComposition: AVVideoComposition?,
        destination: URL,
        startTime: TimeInterval,
        endTime: TimeInterval,
        fps: Int,
        maxDimension: CGFloat,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async -> Bool {
        let span = max(0.1, endTime - startTime)
        let maxFrames = 450
        let rawCount = max(2, Int((span * Double(fps)).rounded()))
        let frameCount = min(maxFrames, rawCount)
        let step = span / Double(frameCount)
        let delay = step

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.videoComposition = videoComposition
        gen.requestedTimeToleranceBefore = CMTime(seconds: step * 0.4, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: step * 0.4, preferredTimescale: 600)
        gen.maximumSize = CGSize(width: maxDimension, height: maxDimension)

        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
        }
        guard let dst = CGImageDestinationCreateWithURL(
            destination as CFURL,
            UTType.gif.identifier as CFString,
            frameCount,
            nil
        ) else {
            return false
        }

        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(dst, fileProps as CFDictionary)

        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay,
            ]
        ]

        var written = 0
        for idx in 0..<frameCount {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: destination)
                return false
            }
            let t = CMTime(seconds: startTime + Double(idx) * step, preferredTimescale: 600)
            if let res = try? await gen.image(at: t) {
                CGImageDestinationAddImage(dst, res.image, frameProps as CFDictionary)
                written += 1
            }
            if idx % 4 == 0 || idx == frameCount - 1 {
                onProgress(Double(idx + 1) / Double(frameCount))
            }
        }
        guard !Task.isCancelled, written > 0, CGImageDestinationFinalize(dst) else {
            try? FileManager.default.removeItem(at: destination)
            return false
        }
        return true
    }

    // MARK: - Observers & Thumbnails

    private func installObservers() {
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cm in
            MainActor.assumeIsolated {
                guard let self else { return }
                let sec = cm.isNumeric ? cm.seconds : 0
                self.currentTime = sec
                if self.isPlaying && sec >= self.trimEnd - 0.03 {
                    self.player.pause()
                    self.isPlaying = false
                    self.seek(to: self.trimStart, autoplay: false)
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.seek(to: self.trimStart, autoplay: false)
            }
        }
    }

    private func loadMetadataAndThumbnails() {
        let a = asset
        thumbnailTask?.cancel()
        thumbnailTask = Task { [weak self] in
            guard let self else { return }
            if let dur = try? await a.load(.duration), !Task.isCancelled, dur.isNumeric, dur.seconds > 0.1 {
                let total = dur.seconds
                if abs(self.duration - total) > 0.1 {
                    self.duration = total
                    if self.trimEnd > total || abs(self.trimEnd - self.video.duration) < 0.2 {
                        self.trimEnd = total
                    }
                }
            }
            let count = 10
            let totalDur = max(0.1, self.duration)
            let gen = AVAssetImageGenerator(asset: a)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 240, height: 140)
            var imgs: [NSImage] = []
            for i in 0..<count {
                guard !Task.isCancelled else { return }
                let sec = (Double(i) + 0.5) / Double(count) * totalDur
                let cm = CMTime(seconds: sec, preferredTimescale: 600)
                if let res = try? await gen.image(at: cm) {
                    imgs.append(NSImage(cgImage: res.image, size: NSSize(width: res.image.width, height: res.image.height)))
                }
            }
            guard !Task.isCancelled else { return }
            if !imgs.isEmpty {
                self.thumbnails = imgs
            }
        }
    }

    private func flash(_ msg: String) {
        statusMessage = msg
        statusClearWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.statusMessage = nil }
        }
        statusClearWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: w)
    }

    static func formatTime(_ sec: TimeInterval) -> String {
        let tenthsTotal = Int((max(0, sec) * 10).rounded())
        let mins = tenthsTotal / 600
        let secs = (tenthsTotal / 10) % 60
        let tenths = tenthsTotal % 10
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }
}

// MARK: - Trình cắt & Xuất GIF UI

private struct RecordingEditorRootView: View {
    @ObservedObject var state: RecordingEditorState
    /// Theo dõi công tắc khối để ẩn/hiện nút "Kệ file" ngay khi Kệ file bật/tắt.
    @ObservedObject private var features = FeatureCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            ZStack {
                Color.black
                PlayerLayerRepresentable(player: state.player)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            studioEffectsBar
            Divider()
            trimTimelineBar
            Divider()
            bottomExportBar
        }
        .frame(minWidth: 840, minHeight: 540)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "film")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.red)
            Text(state.video.url.lastPathComponent)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            Text("\(Int(state.video.pixelSize.width)) × \(Int(state.video.pixelSize.height)) · \(state.video.formattedFileSize)")
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            if let msg = state.statusMessage {
                Text("·  \(msg)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.green)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                state.revealInFinder()
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(WindowIconButtonStyle())
            .help(L("Hiện trong Finder", "Show in Finder"))

            Button(role: .destructive) {
                state.trashVideo()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(WindowIconButtonStyle(destructive: true))
            .help(L("Xoá video vào Thùng rác", "Move video to Trash"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var studioEffectsBar: some View {
        let clickCount = state.video.clickEvents.count
        let zoomOptions: [CGFloat] = [1.5, 1.75, 2.0]
        return HStack(spacing: 12) {
            Toggle(isOn: $state.editStyle.autoZoomEnabled) {
                Label(
                    clickCount > 0
                        ? L("Auto-Zoom (\(clickCount) click)", "Auto-Zoom (\(clickCount) clicks)")
                        : L("Auto-Zoom theo click", "Click Auto-Zoom"),
                    systemImage: "plus.magnifyingglass"
                )
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(clickCount == 0)
            .help(clickCount > 0
                  ? L("Tự phóng to mượt theo các vị trí đã click chuột trong lúc quay", "Smoothly zoom into mouse click positions recorded during capture")
                  : L("Video này không ghi nhận lần click chuột nào", "No mouse clicks recorded in this video"))

            if state.editStyle.autoZoomEnabled && clickCount > 0 {
                HStack(spacing: 4) {
                    ForEach(zoomOptions, id: \.self) { z in
                        let sel = abs(state.editStyle.zoomScale - z) < 0.05
                        Button(String(format: "%.2g×", z)) {
                            state.editStyle.zoomScale = z
                        }
                        .buttonStyle(WindowChipStyle(selected: sel))
                    }
                }
            }

            Divider().frame(height: 18)

            Toggle(isOn: $state.editStyle.beautifyEnabled) {
                Label(L("Khung nền Làm đẹp", "Framed Backdrop"), systemImage: "wand.and.stars")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if state.editStyle.beautifyEnabled {
                HStack(spacing: 5) {
                    ForEach(Array(BeautifyStyle.presets.enumerated()), id: \.offset) { idx, preset in
                        let sel = state.editStyle.presetIndex == idx
                        Button {
                            state.editStyle.presetIndex = idx
                        } label: {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(LinearGradient(
                                    colors: [preset.topLeft.swiftUIColor, preset.bottomRight.swiftUIColor],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                                .frame(width: 22, height: 16)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(sel ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: sel ? 2 : 1)
                                )
                        }
                        .buttonStyle(HoverPlain(scale: 1.06))
                        .help(preset.name)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var trimTimelineBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    state.togglePlay()
                } label: {
                    Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                }
                .buttonStyle(WindowIconButtonStyle(size: 30, cornerRadius: 8))
                .keyboardShortcut(.space, modifiers: [])
                .help(L("Phát / Tạm dừng (Space)", "Play / Pause (Space)"))

                filmstripScrubber
                    .frame(height: 46)
            }

            HStack(spacing: 12) {
                Label(
                    L("Bắt đầu: \(RecordingEditorState.formatTime(state.trimStart))",
                      "In: \(RecordingEditorState.formatTime(state.trimStart))"),
                    systemImage: "arrow.right.to.line"
                )
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)

                Label(
                    L("Kết thúc: \(RecordingEditorState.formatTime(state.trimEnd))",
                      "Out: \(RecordingEditorState.formatTime(state.trimEnd))"),
                    systemImage: "arrow.left.to.line"
                )
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)

                Spacer()

                Text(L("Độ dài đoạn chọn: \(RecordingEditorState.formatTime(state.selectedDuration))",
                       "Selection: \(RecordingEditorState.formatTime(state.selectedDuration))"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }

    private var filmstripScrubber: some View {
        GeometryReader { geo in
            let w = max(40, geo.size.width)
            let h = geo.size.height
            let dur = max(0.1, state.duration)
            let startX = CGFloat(state.trimStart / dur) * w
            let endX = CGFloat(state.trimEnd / dur) * w
            let playX = CGFloat(min(max(0, state.currentTime), dur) / dur) * w
            let minGapPx = max(14, CGFloat(0.25 / dur) * w)

            ZStack(alignment: .leading) {
                // Dải ảnh thumbnail
                HStack(spacing: 0) {
                    if state.thumbnails.isEmpty {
                        Rectangle().fill(Color.primary.opacity(0.12))
                    } else {
                        ForEach(Array(state.thumbnails.enumerated()), id: \.offset) { _, img in
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: w / CGFloat(state.thumbnails.count), height: h)
                                .clipped()
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let frac = min(max(0, val.location.x / w), 1)
                            let target = min(max(state.trimStart, Double(frac) * dur), state.trimEnd)
                            state.seek(to: target, autoplay: false)
                        }
                )

                // Vùng tối bên ngoài khoảng Trim
                if startX > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: startX, height: h)
                        .allowsHitTesting(false)
                }
                if w - endX > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: max(0, w - endX), height: h)
                        .offset(x: endX)
                        .allowsHitTesting(false)
                }

                // Khung viền vùng được chọn
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    .frame(width: max(12, endX - startX), height: h)
                    .offset(x: startX)
                    .allowsHitTesting(false)

                // Thanh Playhead hiện tại
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2.5, height: h + 4)
                    .shadow(color: .black.opacity(0.55), radius: 2)
                    .offset(x: playX - 1.25)
                    .allowsHitTesting(false)

                // Tay kéo Trim trái
                trimHandle(color: .accentColor)
                    .offset(x: startX - 6)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let clampedX = min(max(0, val.location.x), endX - minGapPx)
                                let newStart = Double(clampedX / w) * dur
                                state.trimStart = max(0, newStart)
                                if state.currentTime < state.trimStart {
                                    state.seek(to: state.trimStart)
                                }
                            }
                    )

                // Tay kéo Trim phải
                trimHandle(color: .accentColor)
                    .offset(x: endX - 6)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                let clampedX = max(startX + minGapPx, min(w, val.location.x))
                                let newEnd = Double(clampedX / w) * dur
                                state.trimEnd = min(dur, newEnd)
                                if state.currentTime > state.trimEnd {
                                    state.seek(to: state.trimEnd)
                                }
                            }
                    )
            }
        }
    }

    private func trimHandle(color: Color) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(color)
            .frame(width: 12, height: 48)
            .overlay(
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(0.9))
                    .frame(width: 2, height: 18)
            )
            .contentShape(Rectangle().inset(by: -6))
    }

    private var bottomExportBar: some View {
        VStack(spacing: 8) {
            if state.isExporting {
                HStack(spacing: 10) {
                    ProgressView(value: state.exportProgress)
                        .progressViewStyle(.linear)
                    Text("\(Int((state.exportProgress * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }

            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Text("GIF:")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Picker("", selection: $state.gifFPS) {
                        Text("10 fps").tag(10)
                        Text("15 fps").tag(15)
                        Text("20 fps").tag(20)
                    }
                    .labelsHidden()
                    .frame(width: 78)

                    Picker("", selection: $state.gifMaxWidth) {
                        Text("640px").tag(640)
                        Text("960px").tag(960)
                        Text("1280px").tag(1280)
                    }
                    .labelsHidden()
                    .frame(width: 82)
                }

                Spacer(minLength: 4)

                if features.isEnabled(.shelf) {
                    Button { state.addToShelf() } label: {
                        Label(L("Kệ file", "Shelf"), systemImage: "tray.and.arrow.down")
                    }
                    .glassButton()
                }

                Button { state.copyFile() } label: {
                    Label(L("Sao chép", "Copy"), systemImage: "doc.on.doc")
                }
                .glassButton()

                Button { state.exportGIF(saveAs: false) } label: {
                    Label(L("Xuất GIF", "Export GIF"), systemImage: "photo.on.rectangle.angled")
                }
                .glassButton()
                .disabled(state.isExporting)

                Button { state.exportMP4(saveAs: true) } label: {
                    Text(L("Lưu MP4…", "Save MP4…"))
                }
                .glassButton()
                .disabled(state.isExporting)

                Button { state.exportMP4(saveAs: false) } label: {
                    Label(L("Xuất MP4", "Export MP4"), systemImage: "arrow.down.circle")
                }
                .glassButton(prominent: true)
                .disabled(state.isExporting)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Window Manager

@MainActor
final class RecordingEditorManager: NSObject, NSWindowDelegate {
    static let shared = RecordingEditorManager()

    private var window: NSWindow?
    private var state: RecordingEditorState?

    private override init() { super.init() }

    func open(_ video: RecordedVideo) {
        if let existing = window {
            state?.tearDown()
            existing.delegate = nil
            existing.close()
            window = nil
            state = nil
        }

        let st = RecordingEditorState(video: video)
        st.onClose = { [weak self] in
            self?.window?.close()
        }
        state = st

        let root = RecordingEditorRootView(state: st)
        let host = NSHostingController(rootView: root)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = L("Super Notch · Cắt & Xuất Video", "Super Notch · Trim & Export Video")
        win.contentViewController = host
        win.minSize = NSSize(width: 840, height: 540)
        win.isReleasedWhenClosed = false
        win.collectionBehavior.insert(.moveToActiveSpace)
        win.delegate = self
        if !win.setFrameAutosaveName("SuperNotchRecordingEditor") {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window = win
    }

    func windowWillClose(_ notification: Notification) {
        state?.tearDown()
        state = nil
        window = nil
    }
}
