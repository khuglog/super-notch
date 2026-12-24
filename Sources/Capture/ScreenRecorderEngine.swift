// Super Notch — Engine quay màn hình 60fps H.264/HEVC (ScreenCaptureKit + AVAssetWriter + System Audio & Mic).

import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers
import VideoToolbox

// MARK: - Bộ ghi luồng ScreenCaptureKit + Microphone

private final class StreamWriterCoordinator: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct FinishResult {
        let outputURL: URL
        let hasVideoFrames: Bool
        let needsDualAudioMerge: Bool
        let error: Error?
        /// AVAssetWriter kết thúc ở trạng thái `.failed`: file không mở được, không được coi là video tốt.
        var writerFailed = false
    }

    private let writerQueue = DispatchQueue(label: "com.supernotch.screenrecorder.writer", qos: .userInitiated)
    private let assetWriter: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let sysAudioInput: AVAssetWriterInput?
    private let micAudioInput: AVAssetWriterInput?
    private let micSession: AVCaptureSession?
    private let outputURL: URL
    private let needsDualAudioMerge: Bool

    private struct TimingSnapshot: Sendable {
        var sessionStarted = false
        var isPaused = false
        var firstVideoPTS: CMTime = .zero
        var accumulatedPause: CMTime = .zero
    }
    private let timingLock = OSAllocatedUnfairLock(initialState: TimingSnapshot())

    private var sessionStarted = false
    private var firstVideoPTS: CMTime = .zero
    private var hasVideoFrames = false
    private var isPaused = false
    private var pauseStartClock: CMTime?
    private var accumulatedPause: CMTime = .zero
    private var lastVideoPTS: CMTime = .invalid
    private var lastSysAudioPTS: CMTime = .invalid
    private var lastMicAudioPTS: CMTime = .invalid
    private var finished = false
    private var streamError: Error?
    private var reportedWriterFailure = false

    var onStreamStoppedWithError: (@Sendable (Error) -> Void)?

    init(
        outputURL: URL,
        fileType: AVFileType,
        width: Int,
        height: Int,
        fps: Int,
        codec: RecordingCodec,
        captureSystemAudio: Bool,
        captureMic: Bool,
        needsDualAudioMerge: Bool
    ) throws {
        self.outputURL = outputURL
        self.needsDualAudioMerge = needsDualAudioMerge
        let evenW = max(2, width & ~1)
        let evenH = max(2, height & ~1)

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)

        let bitrate = max(4_000_000, min(24_000_000, Int(Double(evenW * evenH) * Double(fps) * 0.14)))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec.avCodec,
            AVVideoWidthKey: evenW,
            AVVideoHeightKey: evenH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
            ],
        ]
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vIn.expectsMediaDataInRealTime = true
        guard writer.canAdd(vIn) else {
            throw NSError(domain: "SuperNotchRecorder", code: -1, userInfo: [NSLocalizedDescriptionKey: L("Không khởi tạo được bộ mã hoá video", "Failed to initialize video encoder")])
        }
        writer.add(vIn)

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ]

        var sysIn: AVAssetWriterInput?
        if captureSystemAudio {
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aIn.expectsMediaDataInRealTime = true
            if writer.canAdd(aIn) {
                writer.add(aIn)
                sysIn = aIn
            }
        }

        var micIn: AVAssetWriterInput?
        var capSession: AVCaptureSession?
        if captureMic && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let micDevice = AVCaptureDevice.default(for: .audio),
           let devInput = try? AVCaptureDeviceInput(device: micDevice) {
            let mIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            mIn.expectsMediaDataInRealTime = true
            let session = AVCaptureSession()
            session.beginConfiguration()
            let audioOut = AVCaptureAudioDataOutput()
            let configuredMic = session.canAddInput(devInput) && session.canAddOutput(audioOut) && writer.canAdd(mIn)
            if configuredMic {
                session.addInput(devInput)
                session.addOutput(audioOut)
            }
            session.commitConfiguration()
            if configuredMic {
                writer.add(mIn)
                micIn = mIn
                capSession = session
            }
        }

        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "SuperNotchRecorder", code: -2, userInfo: [NSLocalizedDescriptionKey: L("Không bắt đầu ghi tệp video được", "Failed to start writing video file")])
        }

        self.assetWriter = writer
        self.videoInput = vIn
        self.sysAudioInput = sysIn
        self.micAudioInput = micIn
        self.micSession = capSession

        super.init()

        if let capSession, let out = capSession.outputs.first as? AVCaptureAudioDataOutput {
            out.setSampleBufferDelegate(self, queue: writerQueue)
        }
    }

    var sampleQueue: DispatchQueue { writerQueue }

    func currentRecordingTimestamp() -> TimeInterval? {
        let snap = timingLock.withLock { $0 }
        guard snap.sessionStarted, !snap.isPaused else { return nil }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let adjusted = CMTimeSubtract(CMTimeSubtract(now, snap.accumulatedPause), snap.firstVideoPTS)
        guard adjusted.isValid else { return nil }
        return max(0, adjusted.seconds)
    }

    func cancelAndCleanup() {
        writerQueue.async { [weak self] in
            guard let self, !self.finished else { return }
            self.finished = true
            if let s = self.micSession, s.isRunning {
                s.stopRunning()
            }
            self.assetWriter.cancelWriting()
            try? FileManager.default.removeItem(at: self.outputURL)
        }
    }

    func finishSync(timeout: TimeInterval) -> FinishResult? {
        // Hết giờ chờ thì hàng đợi ghi vẫn có thể gán kết quả sau: khoá để đọc/ghi không đua nhau.
        final class ResultBox: @unchecked Sendable {
            private let lock = NSLock()
            private var stored: FinishResult?
            var value: FinishResult? {
                get { lock.withLock { stored } }
                set { lock.withLock { stored = newValue } }
            }
        }
        let sem = DispatchSemaphore(value: 0)
        let box = ResultBox()
        writerQueue.async { [weak self] in
            guard let self, !self.finished else {
                sem.signal()
                return
            }
            self.finished = true
            if let s = self.micSession, s.isRunning {
                s.stopRunning()
            }
            let outURL = self.outputURL
            let dual = self.needsDualAudioMerge
            let streamErr = self.streamError
            let capturedFrames = self.hasVideoFrames
            if self.sessionStarted {
                self.videoInput.markAsFinished()
                self.sysAudioInput?.markAsFinished()
                self.micAudioInput?.markAsFinished()
            } else {
                self.assetWriter.cancelWriting()
                box.value = FinishResult(outputURL: outURL, hasVideoFrames: false, needsDualAudioMerge: dual, error: streamErr)
                sem.signal()
                return
            }
            self.assetWriter.finishWriting { [weak self] in
                box.value = FinishResult(
                    outputURL: outURL,
                    hasVideoFrames: self?.hasVideoFrames ?? capturedFrames,
                    needsDualAudioMerge: dual,
                    error: self?.assetWriter.error ?? streamErr,
                    writerFailed: self?.assetWriter.status == .failed
                )
                sem.signal()
            }
        }
        _ = sem.wait(timeout: .now() + timeout)
        return box.value
    }

    func startMicIfNeeded() {
        guard let micSession else { return }
        writerQueue.async {
            if !micSession.isRunning {
                micSession.startRunning()
            }
        }
    }

    func setPaused(_ paused: Bool) {
        writerQueue.async { [weak self] in
            guard let self, !self.finished else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            if paused && !self.isPaused {
                self.isPaused = true
                self.pauseStartClock = now
                self.timingLock.withLock { $0.isPaused = true }
            } else if !paused && self.isPaused {
                self.isPaused = false
                if let started = self.pauseStartClock {
                    let delta = CMTimeSubtract(now, started)
                    if delta.isValid && CMTimeCompare(delta, .zero) > 0 {
                        self.accumulatedPause = CMTimeAdd(self.accumulatedPause, delta)
                    }
                }
                self.pauseStartClock = nil
                let acc = self.accumulatedPause
                self.timingLock.withLock {
                    $0.isPaused = false
                    $0.accumulatedPause = acc
                }
            }
        }
    }

    func finish() async -> FinishResult {
        await withCheckedContinuation { cont in
            writerQueue.async { [weak self] in
                guard let self else {
                    cont.resume(returning: FinishResult(outputURL: URL(fileURLWithPath: "/"), hasVideoFrames: false, needsDualAudioMerge: false, error: nil))
                    return
                }
                self.finished = true
                if let s = self.micSession, s.isRunning {
                    s.stopRunning()
                }
                let outURL = self.outputURL
                let dual = self.needsDualAudioMerge
                let streamErr = self.streamError
                let capturedFrames = self.hasVideoFrames
                if self.sessionStarted {
                    self.videoInput.markAsFinished()
                    self.sysAudioInput?.markAsFinished()
                    self.micAudioInput?.markAsFinished()
                } else {
                    self.assetWriter.cancelWriting()
                    cont.resume(returning: FinishResult(
                        outputURL: outURL,
                        hasVideoFrames: false,
                        needsDualAudioMerge: dual,
                        error: streamErr
                    ))
                    return
                }
                self.assetWriter.finishWriting { [weak self] in
                    let hasFrames = self?.hasVideoFrames ?? capturedFrames
                    let writerErr = self?.assetWriter.error ?? streamErr
                    cont.resume(returning: FinishResult(
                        outputURL: outURL,
                        hasVideoFrames: hasFrames,
                        needsDualAudioMerge: dual,
                        error: writerErr,
                        writerFailed: self?.assetWriter.status == .failed
                    ))
                }
            }
        }
    }

    // MARK: SCStreamOutput & SCStreamDelegate

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        handleSCBuffer(sampleBuffer, type: type)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        writerQueue.async { [weak self] in
            self?.streamError = error
        }
        onStreamStoppedWithError?(error)
    }

    // MARK: AVCaptureAudioDataOutputSampleBufferDelegate (Micro)

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !finished, !isPaused, sessionStarted,
              let micAudioInput,
              assetWriter.status == .writing,
              micAudioInput.isReadyForMoreMediaData,
              CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer) else { return }

        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let hostPTS: CMTime
        if let micClock = micSession?.synchronizationClock {
            hostPTS = CMSyncConvertTime(rawPTS, from: micClock, to: CMClockGetHostTimeClock())
        } else {
            hostPTS = rawPTS
        }
        guard let retimed = Self.retimeSampleBuffer(sampleBuffer, offset: accumulatedPause, overridePTS: hostPTS) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(retimed)
        guard pts.isValid, CMTimeCompare(pts, firstVideoPTS) >= 0 else { return }
        if lastMicAudioPTS.isValid && CMTimeCompare(pts, lastMicAudioPTS) <= 0 { return }

        if micAudioInput.append(retimed) {
            lastMicAudioPTS = pts
        }
    }

    private func handleSCBuffer(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
        // Bộ ghi hỏng giữa chừng: báo một lần để dừng quay ngay, thay vì quay tiếp vào file hỏng.
        if !finished, assetWriter.status == .failed {
            if !reportedWriterFailure {
                reportedWriterFailure = true
                onStreamStoppedWithError?(assetWriter.error ?? AVError(.unknown))
            }
            return
        }
        guard !finished, !isPaused,
              assetWriter.status == .writing,
              CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer) else { return }

        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let rawStatus = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: rawStatus),
                  status == .complete else { return }
            guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }

            guard let retimed = Self.retimeSampleBuffer(sampleBuffer, offset: accumulatedPause) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(retimed)
            guard pts.isValid else { return }

            if !sessionStarted {
                firstVideoPTS = pts
                assetWriter.startSession(atSourceTime: pts)
                sessionStarted = true
                timingLock.withLock {
                    $0.sessionStarted = true
                    $0.firstVideoPTS = pts
                }
            }
            if lastVideoPTS.isValid && CMTimeCompare(pts, lastVideoPTS) <= 0 { return }
            guard videoInput.isReadyForMoreMediaData else { return }

            if videoInput.append(retimed) {
                lastVideoPTS = pts
                hasVideoFrames = true
            }

        case .audio:
            guard sessionStarted,
                  let sysAudioInput,
                  sysAudioInput.isReadyForMoreMediaData else { return }
            guard let retimed = Self.retimeSampleBuffer(sampleBuffer, offset: accumulatedPause) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(retimed)
            guard pts.isValid, CMTimeCompare(pts, firstVideoPTS) >= 0 else { return }
            if lastSysAudioPTS.isValid && CMTimeCompare(pts, lastSysAudioPTS) <= 0 { return }

            if sysAudioInput.append(retimed) {
                lastSysAudioPTS = pts
            }

        default:
            break
        }
    }

    private static func retimeSampleBuffer(_ sampleBuffer: CMSampleBuffer, offset: CMTime, overridePTS: CMTime? = nil) -> CMSampleBuffer? {
        let needsOffset = offset.isValid && CMTimeCompare(offset, .zero) > 0
        guard needsOffset || overridePTS != nil else { return sampleBuffer }
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr,
              count > 0 else { return nil }
        var timings = Array(repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count) == noErr else {
            return nil
        }
        let origFirstPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let clockDelta: CMTime? = (overridePTS != nil && origFirstPTS.isValid) ? CMTimeSubtract(overridePTS!, origFirstPTS) : nil
        for i in 0..<count {
            if let d = clockDelta, d.isValid {
                if timings[i].presentationTimeStamp.isValid {
                    timings[i].presentationTimeStamp = CMTimeAdd(timings[i].presentationTimeStamp, d)
                }
                if timings[i].decodeTimeStamp.isValid {
                    timings[i].decodeTimeStamp = CMTimeAdd(timings[i].decodeTimeStamp, d)
                }
            }
            if needsOffset {
                if timings[i].presentationTimeStamp.isValid {
                    timings[i].presentationTimeStamp = CMTimeSubtract(timings[i].presentationTimeStamp, offset)
                }
                if timings[i].decodeTimeStamp.isValid {
                    timings[i].decodeTimeStamp = CMTimeSubtract(timings[i].decodeTimeStamp, offset)
                }
            }
        }
        var out: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timings,
            sampleBufferOut: &out
        ) == noErr else { return nil }
        return out
    }
}

// MARK: - ScreenRecorderEngine

@MainActor
final class ScreenRecorderEngine: ObservableObject {
    static let shared = ScreenRecorderEngine()

    @Published private(set) var state: RecordingState = .idle
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var recentRecordings: [RecordedVideo] = []

    private var scStream: SCStream?
    private var coordinator: StreamWriterCoordinator?
    private var finalOutputURL: URL?
    private var elapsedTimer: Timer?
    private var activeSegmentStart: Date?
    private var accumulatedElapsed: TimeInterval = 0
    private var countdownTask: Task<Void, Never>?
    private var prepTask: Task<Void, Never>?
    private let clickRecorder = RecordingClickRecorder()

    var isActive: Bool { state == .recording || state == .paused }
    var isPaused: Bool { state == .paused }
    var countdownRemaining: Int {
        if case .countdown(let n) = state { return n }
        return 0
    }

    private init() {}

    // MARK: - Điều khiển quay

    func toggleQuickRecord() {
        switch state {
        case .recording, .paused:
            stopRecording()
        case .countdown:
            cancelCountdown()
        case .idle:
            startRecording(.fullScreen)
        case .preparing, .finalizing:
            break
        }
    }

    func startRecording(_ mode: RecordingTargetMode, delayOverride: Int? = nil) {
        if case .countdown = state {
            cancelCountdown()
            return
        }
        guard state == .idle else { return }
        state = .preparing

        AppDelegate.shared?.controller.collapse()
        AppDelegate.shared?.lowerAllPanels()

        if mode == .fullScreen {
            let delay = delayOverride ?? RecordingSettings.shared.countdownSeconds
            if delay > 0 {
                runCountdown(seconds: delay) { [weak self] in
                    self?.beginFullScreenRecording()
                }
            } else {
                prepTask?.cancel()
                prepTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    guard !Task.isCancelled else {
                        if self?.state == .preparing { self?.state = .idle }
                        return
                    }
                    self?.beginFullScreenRecording()
                }
            }
            return
        }

        // Chế độ Chọn vùng / Chọn cửa sổ dùng chung Selection Overlay (kính lúp 8× + Space chọn cửa sổ)
        prepTask?.cancel()
        prepTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else {
                if self.state == .preparing { self.state = .idle }
                return
            }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                // Khối Chụp & Quay vừa tắt trong lúc hỏi danh sách cửa sổ: không mở khung chọn vùng.
                guard !Task.isCancelled, FeatureCenter.shared.isEnabled(.capture) else {
                    if self.state == .preparing { self.state = .idle }
                    return
                }
                let myPID = ProcessInfo.processInfo.processIdentifier
                let myBundle = Bundle.main.bundleIdentifier
                let primaryH = CaptureCoords.primaryDisplayHeight

                let windowCandidates: [OverlayWindowCandidate] = content.windows.compactMap { w in
                    guard w.isOnScreen, w.windowLayer == 0 else { return nil }
                    if let bid = w.owningApplication?.bundleIdentifier, bid == myBundle { return nil }
                    if w.owningApplication?.processID == myPID { return nil }
                    let title = (w.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard w.frame.width >= 80, w.frame.height >= 50 else { return nil }
                    if w.frame.height < 64 && title.isEmpty { return nil }
                    return OverlayWindowCandidate(
                        id: w.windowID,
                        frame: CaptureCoords.quartzToAppKit(w.frame, primaryHeight: primaryH),
                        title: title,
                        appName: w.owningApplication?.applicationName ?? ""
                    )
                }

                CaptureSelectionOverlay.present(
                    initialWindowMode: mode == .window,
                    purpose: .recording,
                    frozenSnapshots: nil,
                    windows: windowCandidates
                ) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .cancelled:
                        self.state = .idle
                    case .region(let displayID, let appKitRect, _, _):
                        self.beginRegionRecording(displayID: displayID, appKitRect: appKitRect)
                    case .window(let windowID, let appKitFrame, _, _):
                        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(appKitFrame) }) ?? NSScreen.main ?? NSScreen.screens.first {
                            self.beginWindowRecording(windowID: windowID, appKitFrame: appKitFrame, fallbackScreen: screen)
                        } else {
                            self.state = .idle
                        }
                    }
                }
            } catch {
                self.state = .idle
                self.handlePermissionOrError(error)
            }
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        prepTask?.cancel()
        prepTask = nil
        RegionBorderOverlay.shared.hide()
        state = .idle
    }

    func togglePause() {
        guard isActive, let coordinator else { return }
        if state == .recording {
            if let seg = activeSegmentStart {
                accumulatedElapsed += Date().timeIntervalSince(seg)
                activeSegmentStart = nil
            }
            elapsedSeconds = accumulatedElapsed
            elapsedTimer?.invalidate()
            elapsedTimer = nil
            coordinator.setPaused(true)
            state = .paused
        } else if state == .paused {
            coordinator.setPaused(false)
            activeSegmentStart = Date()
            startElapsedTimer()
            state = .recording
        }
    }

    func stopRecording() {
        guard isActive else { return }
        state = .finalizing
        if let seg = activeSegmentStart {
            accumulatedElapsed += Date().timeIntervalSince(seg)
            activeSegmentStart = nil
        }
        elapsedTimer?.invalidate()
        elapsedTimer = nil

        let stream = scStream
        let coord = coordinator
        let finalURL = finalOutputURL
        scStream = nil
        coordinator = nil
        finalOutputURL = nil

        RegionBorderOverlay.shared.hide()
        InputOverlayController.shared.stop()
        let recordedClicks = clickRecorder.stopAndCollect()
        if !RecordingSettings.shared.showWebcam {
            WebcamOverlayController.shared.hide()
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            if let stream {
                try? await stream.stopCapture()
            }
            guard let coord, let finalURL else {
                self.resetRecordingState()
                return
            }
            let result = await coord.finish()
            if result.writerFailed {
                // Có khung hình thì giữ file để có thể cứu dữ liệu (không mở như một video tốt); không có thì file hỏng, xoá.
                if !result.hasVideoFrames { try? FileManager.default.removeItem(at: result.outputURL) }
                self.resetRecordingState()
                self.handlePermissionOrError(result.error ?? AVError(.unknown))
                return
            }
            if !result.hasVideoFrames {
                try? FileManager.default.removeItem(at: result.outputURL)
                self.resetRecordingState()
                if let err = result.error {
                    self.handlePermissionOrError(err)
                }
                return
            }

            var deliveredURL = finalURL
            if result.needsDualAudioMerge && result.outputURL != finalURL {
                let mergedOK = await Self.exportMOVToMP4(source: result.outputURL, destination: finalURL)
                if mergedOK {
                    try? FileManager.default.removeItem(at: result.outputURL)
                    deliveredURL = finalURL
                } else {
                    let fallbackMOV = finalURL.deletingPathExtension().appendingPathExtension("mov")
                    try? FileManager.default.removeItem(at: fallbackMOV)
                    try? FileManager.default.moveItem(at: result.outputURL, to: fallbackMOV)
                    deliveredURL = fallbackMOV
                }
            }

            let video = await Self.buildRecordedVideo(
                url: deliveredURL,
                fallbackDuration: self.accumulatedElapsed,
                clickEvents: recordedClicks
            )
            self.resetRecordingState()
            self.handleFinishedVideo(video)
        }
    }

    /// Khối Chụp & Quay tắt: đang quay thì dừng và lưu y như bấm nút Dừng (cùng `stopRecording()`).
    /// Chưa quay thật (đếm ngược / chuẩn bị) thì huỷ sạch: không file, không trình sửa, không thông báo.
    /// Khung chọn vùng đang mở do `FeatureLifecycle` đóng (kết quả `.cancelled` đưa về `.idle`); việc dựng luồng
    /// đang dở thì `startCapturePipeline` tự huỷ khi thấy khối đã tắt.
    func stopForFeatureOff() {
        switch state {
        case .recording, .paused: stopRecording()
        case .countdown: cancelCountdown()
        case .preparing:
            // Đang chờ trước khi chọn vùng / bắt đầu toàn màn hình: huỷ ngay (nhánh huỷ của `prepTask` đưa về `.idle`).
            prepTask?.cancel()
            prepTask = nil
        case .idle, .finalizing: break
        }
    }

    func tearDownForTermination() {
        countdownTask?.cancel()
        countdownTask = nil
        prepTask?.cancel()
        prepTask = nil
        RegionBorderOverlay.shared.hide()
        InputOverlayController.shared.stop()
        _ = clickRecorder.stopAndCollect()
        WebcamOverlayController.shared.hide()
        elapsedTimer?.invalidate()
        elapsedTimer = nil

        let stream = scStream
        let coord = coordinator
        let finalURL = finalOutputURL
        scStream = nil
        coordinator = nil
        finalOutputURL = nil

        if let stream {
            let sem = DispatchSemaphore(value: 0)
            stream.stopCapture { _ in sem.signal() }
            _ = sem.wait(timeout: .now() + 0.8)
        }
        if let coord {
            // Hết giờ (nil) thì bộ ghi vẫn đang hoàn tất: để nguyên file, chỉ xoá khi chắc chắn không có khung hình.
            if let res = coord.finishSync(timeout: 1.5) {
                if !res.hasVideoFrames {
                    try? FileManager.default.removeItem(at: res.outputURL)
                } else if res.needsDualAudioMerge, let finalURL, res.outputURL != finalURL {
                    let fallbackMOV = finalURL.deletingPathExtension().appendingPathExtension("mov")
                    try? FileManager.default.removeItem(at: fallbackMOV)
                    try? FileManager.default.moveItem(at: res.outputURL, to: fallbackMOV)
                }
            }
        }
        state = .idle
    }

    // MARK: - Hành động với video đã quay

    func registerSavedVideo(at url: URL) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let video = await Self.buildRecordedVideo(url: url, fallbackDuration: 0)
            self.recordVideo(video)
            if RecordingSettings.shared.autoAddToShelf && FeatureCenter.shared.isEnabled(.shelf) {
                AppDelegate.shared?.model.addToShelf([url])
            }
        }
    }

    func copyVideoToClipboard(_ video: RecordedVideo) {
        guard FileManager.default.fileExists(atPath: video.url.path) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([video.url as NSURL])
        ClipboardWatcher.shared?.ignore(pb.changeCount)
    }

    func addToShelf(_ video: RecordedVideo) {
        guard FileManager.default.fileExists(atPath: video.url.path) else { return }
        AppDelegate.shared?.model.addToShelf([video.url])
    }

    func deleteVideo(_ video: RecordedVideo) {
        if FileManager.default.fileExists(atPath: video.url.path) {
            try? FileManager.default.trashItem(at: video.url, resultingItemURL: nil)
            AppDelegate.shared?.model.removeFromShelf([video.url])
        }
        recentRecordings.removeAll { $0.id == video.id }
    }

    // MARK: - Khởi tạo SCStream theo từng chế độ

    private func beginFullScreenRecording() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen, let did = CaptureCoords.displayID(for: screen) else {
            state = .idle
            return
        }
        startCapturePipeline(targetDisplayID: did, screen: screen, regionRect: nil, targetWindowID: nil)
    }

    private func beginRegionRecording(displayID: CGDirectDisplayID, appKitRect: CGRect) {
        guard let screen = NSScreen.screens.first(where: { CaptureCoords.displayID(for: $0) == displayID }) ?? NSScreen.main else {
            state = .idle
            return
        }
        RegionBorderOverlay.shared.show(appKitRect: appKitRect)
        startCapturePipeline(targetDisplayID: displayID, screen: screen, regionRect: appKitRect, targetWindowID: nil)
    }

    private func beginWindowRecording(windowID: CGWindowID, appKitFrame: CGRect, fallbackScreen: NSScreen) {
        let did = CaptureCoords.displayID(for: fallbackScreen) ?? CGMainDisplayID()
        let startNow: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            RegionBorderOverlay.shared.show(appKitRect: appKitFrame)
            self.startCapturePipeline(targetDisplayID: did, screen: fallbackScreen, regionRect: nil, targetWindowID: windowID)
        }
        let delay = RecordingSettings.shared.countdownSeconds
        if delay > 0 {
            RegionBorderOverlay.shared.show(appKitRect: appKitFrame)
            runCountdown(seconds: delay) { [weak self] in
                self?.startCapturePipeline(targetDisplayID: did, screen: fallbackScreen, regionRect: nil, targetWindowID: windowID)
            }
        } else {
            startNow()
        }
    }

    private func startCapturePipeline(
        targetDisplayID: CGDirectDisplayID,
        screen: NSScreen,
        regionRect: CGRect?,
        targetWindowID: CGWindowID?
    ) {
        // Khối Chụp & Quay vừa tắt trong lúc chọn vùng / đếm ngược: không bắt đầu quay.
        guard FeatureCenter.shared.isEnabled(.capture) else {
            abortPipeline()
            return
        }
        let settings = RecordingSettings.shared
        if settings.showWebcam && targetWindowID == nil {
            WebcamOverlayController.shared.showIfAuthorized()
        }
        if (settings.showClickHighlight || settings.showKeystrokes) && targetWindowID == nil {
            InputOverlayController.shared.start(
                showClicks: settings.showClickHighlight,
                showKeys: settings.showKeystrokes
            )
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            // Chờ ngắn để cửa sổ Webcam / Input HUD kịp đăng ký với WindowServer trước khi lấy SCShareableContent.
            try? await Task.sleep(nanoseconds: 120_000_000)
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                // Khối Chụp & Quay tắt trong lúc chờ / lấy danh sách màn hình (.preparing): dừng ở đây,
                // không tạo writer, không dựng luồng rồi lại huỷ.
                guard FeatureCenter.shared.isEnabled(.capture) else {
                    self.abortPipeline()
                    return
                }
                let myPID = ProcessInfo.processInfo.processIdentifier
                let myBundle = Bundle.main.bundleIdentifier
                let selfApps = content.applications.filter {
                    (myBundle != nil && $0.bundleIdentifier == myBundle) || $0.processID == myPID
                }

                var allowedOwnIDs = InputOverlayController.shared.windowNumbers.compactMap { $0 > 0 ? CGWindowID($0) : nil }
                if let camWN = WebcamOverlayController.shared.windowNumber, camWN > 0 {
                    allowedOwnIDs.append(CGWindowID(camWN))
                }
                let allowedSet = Set(allowedOwnIDs)
                let exceptedSCWindows = content.windows.filter { allowedSet.contains($0.windowID) }

                let filter: SCContentFilter
                let cfg = SCStreamConfiguration()
                let pxW: Int
                let pxH: Int
                let scale = screen.backingScaleFactor

                if let wid = targetWindowID {
                    guard let scWin = content.windows.first(where: { $0.windowID == wid }) else {
                        self.abortPipeline()
                        return
                    }
                    filter = SCContentFilter(desktopIndependentWindow: scWin)
                    let pxScale = filter.pointPixelScale > 0 ? CGFloat(filter.pointPixelScale) : scale
                    let rect = filter.contentRect.isEmpty ? scWin.frame : filter.contentRect
                    cfg.ignoreShadowsSingleWindow = false
                    pxW = max(2, Int((rect.width * pxScale).rounded()) & ~1)
                    pxH = max(2, Int((rect.height * pxScale).rounded()) & ~1)
                } else {
                    guard let scDisplay = content.displays.first(where: { $0.displayID == targetDisplayID }) else {
                        self.abortPipeline()
                        return
                    }
                    filter = SCContentFilter(display: scDisplay, excludingApplications: selfApps, exceptingWindows: exceptedSCWindows)
                    if let regionRect {
                        let localX = regionRect.minX - screen.frame.minX
                        let localTopY = screen.frame.maxY - regionRect.maxY
                        cfg.sourceRect = CGRect(x: localX, y: localTopY, width: regionRect.width, height: regionRect.height)
                        pxW = max(2, Int((regionRect.width * scale).rounded()) & ~1)
                        pxH = max(2, Int((regionRect.height * scale).rounded()) & ~1)
                    } else {
                        pxW = max(2, Int((CGFloat(scDisplay.width) * scale).rounded()) & ~1)
                        pxH = max(2, Int((CGFloat(scDisplay.height) * scale).rounded()) & ~1)
                    }
                }

                cfg.width = pxW
                cfg.height = pxH
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.fps.rawValue))
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                cfg.queueDepth = 5
                cfg.showsCursor = settings.showCursor
                cfg.capturesAudio = settings.captureSystemAudio
                cfg.excludesCurrentProcessAudio = true
                cfg.sampleRate = 48_000
                cfg.channelCount = 2

                let dir = settings.saveDirectoryURL
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let finalMP4 = CaptureCoords.uniqueFileURL(
                    in: dir,
                    baseName: CaptureCoords.defaultTimestampName(prefix: "SuperNotch Recording"),
                    ext: "mp4"
                )

                let wantMic = settings.captureMicrophone
                    && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                    && (AVCaptureDevice.default(for: .audio).flatMap { try? AVCaptureDeviceInput(device: $0) } != nil)
                let dualAudio = settings.captureSystemAudio && wantMic
                let writerURL = dualAudio
                    ? FileManager.default.temporaryDirectory.appendingPathComponent("SuperNotchRec-\(UUID().uuidString).mov")
                    : finalMP4
                let writerFileType: AVFileType = dualAudio ? .mov : .mp4

                var createdCoord: StreamWriterCoordinator?
                do {
                    let coord = try StreamWriterCoordinator(
                        outputURL: writerURL,
                        fileType: writerFileType,
                        width: pxW,
                        height: pxH,
                        fps: settings.fps.rawValue,
                        codec: settings.codec,
                        captureSystemAudio: settings.captureSystemAudio,
                        captureMic: wantMic,
                        needsDualAudioMerge: dualAudio
                    )
                    createdCoord = coord
                    coord.onStreamStoppedWithError = { [weak self] error in
                        Task { @MainActor [weak self] in
                            guard let self, self.isActive else { return }
                            Diag.log("Luồng quay dừng do lỗi: \(error.localizedDescription)")
                            self.stopRecording()
                        }
                    }

                    let stream = SCStream(filter: filter, configuration: cfg, delegate: coord)
                    try stream.addStreamOutput(coord, type: .screen, sampleHandlerQueue: coord.sampleQueue)
                    if settings.captureSystemAudio {
                        try stream.addStreamOutput(coord, type: .audio, sampleHandlerQueue: coord.sampleQueue)
                    }

                    try await stream.startCapture()
                    // Khối Chụp & Quay tắt đúng lúc đang dựng luồng (chưa quay thật): huỷ sạch, không lưu file,
                    // không mở trình sửa, không hiện thông báo.
                    guard FeatureCenter.shared.isEnabled(.capture) else {
                        try? await stream.stopCapture()
                        coord.cancelAndCleanup()
                        try? FileManager.default.removeItem(at: writerURL)
                        self.abortPipeline()
                        return
                    }
                    coord.startMicIfNeeded()
                    PermissionCenter.shared.markScreenRecordingGranted()

                    let fixedTargetRect: CGRect? = regionRect ?? (targetWindowID == nil ? screen.frame : nil)
                    let widForClicks = targetWindowID
                    self.clickRecorder.start(
                        targetRectProvider: {
                            if let fixed = fixedTargetRect { return fixed }
                            guard let wid = widForClicks else { return nil }
                            return Self.liveAppKitWindowFrame(windowID: wid)
                        },
                        timestampProvider: { [weak coord] in
                            coord?.currentRecordingTimestamp()
                        }
                    )

                    self.finalOutputURL = finalMP4
                    self.coordinator = coord
                    self.scStream = stream
                    self.accumulatedElapsed = 0
                    self.elapsedSeconds = 0
                    self.activeSegmentStart = Date()
                    self.state = .recording
                    self.startElapsedTimer()
                } catch {
                    createdCoord?.cancelAndCleanup()
                    try? FileManager.default.removeItem(at: writerURL)
                    throw error
                }
            } catch {
                self.abortPipeline()
                self.handlePermissionOrError(error)
            }
        }
    }

    private func abortPipeline() {
        RegionBorderOverlay.shared.hide()
        InputOverlayController.shared.stop()
        _ = clickRecorder.stopAndCollect()
        if !RecordingSettings.shared.showWebcam {
            WebcamOverlayController.shared.hide()
        }
        resetRecordingState()
    }

    private static func liveAppKitWindowFrame(windowID: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = list.first,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let qzRect = CGRect(dictionaryRepresentation: boundsDict) else {
            return nil
        }
        return CaptureCoords.quartzToAppKit(qzRect, primaryHeight: CaptureCoords.primaryDisplayHeight)
    }

    private func resetRecordingState() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        activeSegmentStart = nil
        accumulatedElapsed = 0
        elapsedSeconds = 0
        state = .idle
    }

    private func startElapsedTimer() {
        elapsedTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .recording, let seg = self.activeSegmentStart else { return }
                self.elapsedSeconds = self.accumulatedElapsed + Date().timeIntervalSince(seg)
            }
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        elapsedTimer = t
    }

    private func runCountdown(seconds: Int, completion: @escaping @MainActor () -> Void) {
        countdownTask?.cancel()
        state = .countdown(seconds)
        countdownTask = Task { @MainActor [weak self] in
            var left = seconds
            while left > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                left -= 1
                if left > 0 {
                    self.state = .countdown(left)
                }
            }
            guard !Task.isCancelled, let self else { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            self.state = .preparing
            completion()
        }
    }

    private func handleFinishedVideo(_ video: RecordedVideo) {
        recordVideo(video)
        if RecordingSettings.shared.autoAddToShelf && FeatureCenter.shared.isEnabled(.shelf) {
            AppDelegate.shared?.model.addToShelf([video.url])
        }
        // Khối Chụp & Quay vừa bị tắt giữa lúc quay (`stopForFeatureOff`): file đã lưu nhưng thẻ `.recording`
        // bị chặn theo khối, nên báo bằng toast `.message` (lõi) để người dùng biết bản quay nằm đâu.
        guard FeatureCenter.shared.isEnabled(.capture) else {
            let name = video.url.lastPathComponent
            AppDelegate.shared?.model.showTransient(
                .message(symbol: "checkmark.circle.fill",
                         title: L("Đã lưu bản quay: \(name)", "Recording saved: \(name)"),
                         detail: ""),
                seconds: 4)
            Diag.log("Đã lưu video quay màn hình (khối Chụp & Quay tắt): \(name)")
            return
        }
        if RecordingSettings.shared.openEditorAfterStop {
            RecordingEditorManager.shared.open(video)
        } else {
            AppDelegate.shared?.model.showTransient(.recording(video), seconds: 9.0)
        }
        Diag.log("Đã lưu video quay màn hình: \(video.url.lastPathComponent)")
    }

    private func recordVideo(_ video: RecordedVideo) {
        recentRecordings.removeAll { $0.id == video.id || $0.url == video.url }
        recentRecordings.insert(video, at: 0)
        if recentRecordings.count > 8 {
            recentRecordings.removeLast(recentRecordings.count - 8)
        }
    }

    private func handlePermissionOrError(_ error: Error) {
        let isTCCDenied: Bool = {
            if let scErr = error as? SCStreamError, scErr.code == .userDeclined { return true }
            let ns = error as NSError
            if ns.domain == SCStreamErrorDomain && ns.code == -3801 { return true }
            return !CGPreflightScreenCaptureAccess()
        }()
        if isTCCDenied {
            Diag.log("Quay màn hình cần quyền Ghi màn hình: \(error.localizedDescription)")
            PermissionCenter.shared.refresh()
            AppDelegate.shared?.model.showTransient(.permissionRequired(.screenRecording), seconds: 8.0)
        } else {
            Diag.log("Quay màn hình lỗi: \(error.localizedDescription)")
            AppDelegate.shared?.model.showTransient(
                .message(
                    symbol: "exclamationmark.triangle",
                    title: L("Không quay được màn hình", "Recording failed"),
                    detail: error.localizedDescription
                ),
                seconds: 4.5
            )
        }
    }

    // MARK: - Helpers

    private nonisolated static func exportMOVToMP4(source: URL, destination: URL) async -> Bool {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return false
        }
        session.outputURL = destination
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                cont.resume()
            }
        }
        return session.status == .completed
    }

    private nonisolated static func buildRecordedVideo(
        url: URL,
        fallbackDuration: TimeInterval,
        clickEvents: [RecordingClickEvent] = []
    ) async -> RecordedVideo {
        let asset = AVURLAsset(url: url)
        let durCM = (try? await asset.load(.duration)) ?? .zero
        let duration = durCM.isNumeric && durCM.seconds > 0 ? durCM.seconds : fallbackDuration

        var pxSize = CGSize(width: 1280, height: 720)
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let nat = try? await track.load(.naturalSize),
           let xf = try? await track.load(.preferredTransform) {
            let applied = nat.applying(xf)
            pxSize = CGSize(width: abs(applied.width), height: abs(applied.height))
        }

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        let thumbTime = CMTime(seconds: min(0.3, max(0, duration * 0.15)), preferredTimescale: 600)
        var thumb: NSImage?
        if let res = try? await gen.image(at: thumbTime) {
            thumb = NSImage(cgImage: res.image, size: NSSize(width: res.image.width, height: res.image.height))
        }

        let sizeBytes: Int64 = {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(vals?.fileSize ?? 0)
        }()

        return RecordedVideo(
            url: url,
            duration: duration,
            pixelSize: pxSize,
            fileSizeBytes: sizeBytes,
            thumbnail: thumb,
            clickEvents: clickEvents
        )
    }
}
