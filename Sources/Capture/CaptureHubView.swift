// Super Notch — Tab 3: Chụp & Quay (Chụp màn hình nâng cao, OCR, Ghim nổi, Lấy mã màu, Quay màn hình 60fps).

import AppKit
import AVFoundation
import SwiftUI

enum CaptureHubSubTab: String, CaseIterable, NotchSubTabItem {
    case screenshot
    case recording

    var id: String { rawValue }

    var title: String {
        switch self {
        case .screenshot: return L("Chụp ảnh", "Screenshot")
        case .recording: return L("Quay hình", "Record")
        }
    }

    var symbol: String {
        switch self {
        case .screenshot: return "camera.viewfinder"
        case .recording: return "record.circle"
        }
    }
}

/// Hàng nổi bật của Chụp & Quay: 2 mục con (Chụp ảnh / Quay video) và phần phụ theo ngữ cảnh
/// (cấp quyền, Sửa ảnh vừa chụp, đồng hồ quay + Dừng, hoặc gợi ý phím tắt nếu còn chỗ).
struct CaptureHeaderAccessory: View {
    @ObservedObject private var perms = PermissionCenter.shared
    @ObservedObject private var engine = CaptureEngine.shared
    @ObservedObject private var recorder = ScreenRecorderEngine.shared
    @AppStorage("captureHubSubTab") private var subTabRaw = CaptureHubSubTab.screenshot.rawValue

    private var subTab: CaptureHubSubTab {
        CaptureHubSubTab(rawValue: subTabRaw) ?? .screenshot
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showHint: true)
            row(showHint: false)
        }
    }

    private func row(showHint: Bool) -> some View {
        let subTabBinding = Binding<CaptureHubSubTab>(
            get: { subTab },
            set: { subTabRaw = $0.rawValue }
        )
        return HStack(spacing: 6) {
            NotchSubTabBar(items: CaptureHubSubTab.allCases, selection: subTabBinding, tint: NotchPalette.accent)
            Spacer(minLength: 0)

            if subTab == .screenshot {
                if !perms.screenRecordingGranted {
                    ScreenRecordingPermissionMenu()
                } else if engine.recentCaptures.count > 1 {
                    NotchPillMenu(
                        title: L("Sửa gần đây (\(engine.recentCaptures.count))", "Recent (\(engine.recentCaptures.count))"),
                        symbol: "pencil.and.outline",
                        compact: true,
                        tint: NotchPalette.accent,
                        tier: .tinted
                    ) {
                        ForEach(Array(engine.recentCaptures.enumerated()), id: \.element.id) { idx, shot in
                            Button {
                                AppDelegate.shared?.controller.collapse(restoreFocus: false)
                                ScreenshotEditorManager.shared.open(shot)
                            } label: {
                                let w = Int(shot.pixelSize.width)
                                let h = Int(shot.pixelSize.height)
                                let prefix = idx == 0 ? L("Mới nhất", "Latest") : "#\(idx + 1)"
                                Text("\(prefix) · \(w)×\(h) · \(shot.createdAt.formatted(date: .omitted, time: .shortened))")
                            }
                        }
                    }
                } else if let last = engine.recentCaptures.first {
                    Button {
                        AppDelegate.shared?.controller.collapse(restoreFocus: false)
                        ScreenshotEditorManager.shared.open(last)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil.and.outline")
                            Text(L("Sửa ảnh vừa chụp", "Edit Latest"))
                        }
                    }
                    .buttonStyle(NotchButtonStyle(.tinted, tint: NotchPalette.accent, size: .compact))
                } else if showHint {
                    Text(L("⌃⇧A vùng · ⌃⇧S cuộn · ⌃⇧W cửa sổ · ⌃⇧O OCR", "⌃⇧A region · ⌃⇧S scroll · ⌃⇧W window · ⌃⇧O OCR"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .fixedSize()
                }
            } else {
                if !perms.screenRecordingGranted {
                    ScreenRecordingPermissionMenu()
                } else if recorder.isActive {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(recorder.isPaused ? NotchPalette.warning : NotchPalette.destructive)
                            .frame(width: 7, height: 7)
                        Text(formatClock(recorder.elapsedSeconds))
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(recorder.isPaused ? NotchPalette.warning : NotchPalette.destructive)
                        Button(L("Dừng", "Stop")) {
                            recorder.stopRecording()
                        }
                        .buttonStyle(NotchButtonStyle(.destructivePrimary, size: .compact))
                    }
                } else if recorder.recentRecordings.count > 1 {
                    NotchPillMenu(
                        title: L("Video gần đây (\(recorder.recentRecordings.count))", "Recent (\(recorder.recentRecordings.count))"),
                        symbol: "scissors",
                        compact: true,
                        tint: NotchPalette.accent,
                        tier: .tinted
                    ) {
                        ForEach(Array(recorder.recentRecordings.enumerated()), id: \.element.id) { idx, vid in
                            Button {
                                AppDelegate.shared?.controller.collapse(restoreFocus: false)
                                RecordingEditorManager.shared.open(vid)
                            } label: {
                                let prefix = idx == 0 ? L("Mới nhất", "Latest") : "#\(idx + 1)"
                                Text("\(prefix) · \(formatClock(vid.duration)) · \(vid.createdAt.formatted(date: .omitted, time: .shortened))")
                            }
                        }
                    }
                } else if let last = recorder.recentRecordings.first {
                    Button {
                        AppDelegate.shared?.controller.collapse(restoreFocus: false)
                        RecordingEditorManager.shared.open(last)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "scissors")
                            Text(L("Cắt / Xuất video vừa quay", "Trim Latest"))
                        }
                    }
                    .buttonStyle(NotchButtonStyle(.tinted, tint: NotchPalette.accent, size: .compact))
                } else if showHint {
                    Text(L("⌃⇧R quay/dừng · H.264/HEVC 60fps · xuất MP4 & GIF", "⌃⇧R record/stop · H.264/HEVC 60fps · MP4 & GIF"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}

struct CaptureHubView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var perms = PermissionCenter.shared
    @ObservedObject private var engine = CaptureEngine.shared
    @ObservedObject private var settings = CaptureSettings.shared
    @ObservedObject private var recorder = ScreenRecorderEngine.shared
    @ObservedObject private var recSettings = RecordingSettings.shared
    @AppStorage("captureHubSubTab") private var subTabRaw = CaptureHubSubTab.screenshot.rawValue

    private var subTab: CaptureHubSubTab {
        CaptureHubSubTab(rawValue: subTabRaw) ?? .screenshot
    }

    var body: some View {
        VStack(spacing: 7) {
            Group {
                switch subTab {
                case .screenshot: screenshotGrid
                case .recording: recordingGrid
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private var screenshotGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: cols, spacing: 8) {
            activeCard(
                symbol: "crop",
                tint: NotchPalette.neutral,
                title: L("Chụp vùng, Cuộn & Ghim", "Region, Scroll & Pin"),
                detail: L("Vùng 8× · Cuộn web dài · Ghim nổi", "8× region · Long scroll · Pin")
            ) {
                Button {
                    engine.startCapture(.pinRegion)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "pin.fill").font(.system(size: 9.5, weight: .semibold))
                        Text(L("Ghim", "Pin"))
                    }
                }
                .buttonStyle(PillButton(compact: true))
                .help(L("Khoanh vùng rồi ghim nổi trên màn hình", "Select area and pin floating on screen"))

                Button(L("Chụp cuộn", "Scroll")) {
                    engine.startCapture(.scroll)
                }
                .buttonStyle(PillButton(compact: true))
                .help(L("Chụp cuộn trang web / tài liệu dài (⌃⇧S)", "Capture scrolling long webpage or document (⌃⇧S)"))

                Button(L("Chụp vùng", "Region")) {
                    engine.startCapture(.region)
                }
                .buttonStyle(PillButton(prominent: true, compact: true))
            }

            activeCard(
                symbol: "macwindow.badge.plus",
                tint: NotchPalette.neutral,
                title: L("Cửa sổ & Toàn màn hình", "Window & Full Screen"),
                detail: L("Hẹn giờ: \(settings.delaySeconds == 0 ? L("Tắt", "Off") : "\(settings.delaySeconds)s") · \(settings.windowShadow ? "Kèm bóng đổ" : "Không bóng đổ")",
                          "Timer: \(settings.delaySeconds == 0 ? "Off" : "\(settings.delaySeconds)s") · \(settings.windowShadow ? "Shadow" : "No shadow")")
            ) {
                NotchPillMenu(
                    title: settings.delaySeconds == 0 ? "0s" : "\(settings.delaySeconds)s",
                    showChevron: false,
                    compact: true
                ) {
                    ForEach([0, 3, 5], id: \.self) { sec in
                        Button {
                            settings.delaySeconds = sec
                        } label: {
                            HStack {
                                Text(sec == 0 ? L("Không hẹn giờ", "No delay") : L("Hẹn \(sec) giây", "\(sec)s delay"))
                                if settings.delaySeconds == sec { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                .help(L("Hẹn giờ trước khi chụp toàn màn hình", "Countdown before full-screen capture"))

                Button(L("Cửa sổ", "Window")) {
                    engine.startCapture(.window)
                }
                .buttonStyle(PillButton(compact: true))

                Button(L("Toàn màn", "Full Screen")) {
                    engine.startCapture(.fullScreen)
                }
                .buttonStyle(PillButton(prominent: true, compact: true))
            }

            activeCard(
                symbol: "text.viewfinder",
                tint: NotchPalette.neutral,
                title: L("Chụp chữ (OCR)", "Capture Text (OCR)"),
                detail: L("Quét chữ Việt/Anh vào Bộ nhớ tạm", "Recognize text directly to Clipboard")
            ) {
                Button(L("Quét chữ", "OCR")) {
                    engine.startCapture(.ocr)
                }
                .buttonStyle(PillButton(prominent: true, compact: true))
            }

            activeCard(
                symbol: "eyedropper.halffull",
                tint: NotchPalette.neutral,
                title: L("Lấy màu & Đo kích thước", "Color & Measure"),
                detail: m.lastColor.map { L("Vừa lấy \($0) · Đo pixel UI", "Picked \($0) · UI Measure") }
                    ?? L("Lấy mã màu & đo kích thước UI", "Pick pixel color & measure UI")
            ) {
                if let hex = m.lastColor, let c = ClipParse.color(hex) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color(nsColor: c))
                        .frame(width: 18, height: 18)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.3)))
                }
                Button(L("Đo", "Measure")) { ScreenMeasureOverlay.shared.start() }
                    .buttonStyle(PillButton(compact: true))
                    .help(L("Đo khoảng cách & kích thước phần tử UI trên màn hình", "Measure UI element distances and sizes on screen"))
                Button(L("Lấy màu", "Pick")) { ColorPick.start(m) }
                    .buttonStyle(PillButton(prominent: true, compact: true))
            }
        }
    }

    private var recordingGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        let recCardTint: Color = recorder.isActive
            ? (recorder.isPaused ? NotchPalette.warning : NotchPalette.destructive)
            : NotchPalette.neutral
        return LazyVGrid(columns: cols, spacing: 8) {
            activeCard(
                symbol: "record.circle",
                tint: recCardTint,
                title: L("Quay toàn màn hình", "Record Full Screen"),
                detail: L("\(recSettings.codec.shortTitle) \(recSettings.fps.title) · Hẹn giờ: \(recSettings.countdownSeconds == 0 ? L("Tắt", "Off") : "\(recSettings.countdownSeconds)s")",
                          "\(recSettings.codec.shortTitle) \(recSettings.fps.title) · Timer: \(recSettings.countdownSeconds == 0 ? "Off" : "\(recSettings.countdownSeconds)s")")
            ) {
                if recorder.isActive {
                    Button(recorder.isPaused ? L("Tiếp", "Resume") : L("Tạm dừng", "Pause")) {
                        recorder.togglePause()
                    }
                    .buttonStyle(PillButton(compact: true))

                    Button(L("Dừng", "Stop")) {
                        recorder.stopRecording()
                    }
                    .buttonStyle(NotchButtonStyle(.destructivePrimary, size: .compact))
                } else {
                    NotchPillMenu(
                        title: recSettings.countdownSeconds == 0 ? "0s" : "\(recSettings.countdownSeconds)s",
                        showChevron: false,
                        compact: true
                    ) {
                        ForEach([0, 3, 5], id: \.self) { sec in
                            Button {
                                recSettings.countdownSeconds = sec
                            } label: {
                                HStack {
                                    Text(sec == 0 ? L("Không đếm ngược", "No countdown") : L("Đếm ngược \(sec) giây", "\(sec)s countdown"))
                                    if recSettings.countdownSeconds == sec { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                    .help(L("Đếm ngược trước khi quay toàn màn hình", "Countdown before full-screen recording"))

                    Button(L("Quay", "Record")) {
                        recorder.startRecording(.fullScreen)
                    }
                    .buttonStyle(PillButton(prominent: true, compact: true))
                }
            }

            activeCard(
                symbol: "rectangle.dashed.badge.record",
                tint: NotchPalette.neutral,
                title: L("Quay vùng & Cửa sổ", "Record Region & Window"),
                detail: L("Chọn vùng/cửa sổ · bấm Space để đổi", "Select region or window · Space switches")
            ) {
                Button(L("Cửa sổ", "Window")) {
                    recorder.startRecording(.window)
                }
                .buttonStyle(PillButton(compact: true))
                .disabled(recorder.isActive)

                Button(L("Quay vùng", "Region")) {
                    recorder.startRecording(.region)
                }
                .buttonStyle(PillButton(prominent: true, compact: true))
                .disabled(recorder.isActive)
            }

            activeCard(
                symbol: "waveform.and.mic",
                tint: NotchPalette.neutral,
                title: L("Âm thanh hệ thống & Micro", "System Audio & Mic"),
                detail: L("Thu tiếng của máy và tiếng nói qua micro", "Record your Mac's sound and your voice")
            ) {
                toggleChip(
                    symbol: "speaker.wave.2.fill",
                    label: L("Máy", "System"),
                    active: recSettings.captureSystemAudio,
                    tint: NotchPalette.accent,
                    help: L("Thu âm thanh hệ thống", "Capture system audio")
                ) {
                    recSettings.captureSystemAudio.toggle()
                }
                toggleChip(
                    symbol: recSettings.captureMicrophone ? "mic.fill" : "mic.slash",
                    label: "Mic",
                    active: recSettings.captureMicrophone,
                    tint: NotchPalette.accent,
                    help: L("Thu âm từ Micro", "Capture microphone audio")
                ) {
                    if recSettings.captureMicrophone {
                        recSettings.captureMicrophone = false
                    } else {
                        let st = AVCaptureDevice.authorizationStatus(for: .audio)
                        if st == .authorized {
                            recSettings.captureMicrophone = true
                        } else {
                            PermissionCenter.shared.requestMicrophone(collapseNotch: true) {
                                RecordingSettings.shared.captureMicrophone = true
                            }
                        }
                    }
                }
            }

            activeCard(
                symbol: "person.crop.circle",
                tint: NotchPalette.neutral,
                title: L("Webcam & Hiệu ứng HUD", "Webcam & Input HUD"),
                detail: L("Camera kéo thả · hiệu ứng click & phím", "Draggable camera · click & key HUD")
            ) {
                toggleChip(
                    symbol: "video.fill",
                    label: "Cam",
                    active: recSettings.showWebcam,
                    tint: NotchPalette.accent,
                    help: L("Hiện khung Webcam nổi khi quay", "Show floating Webcam overlay")
                ) {
                    recSettings.showWebcam.toggle()
                    if recSettings.showWebcam {
                        WebcamOverlayController.shared.showIfAuthorized()
                    } else {
                        WebcamOverlayController.shared.hide()
                    }
                }
                toggleChip(
                    symbol: "cursorarrow.click.2",
                    label: L("Click", "Click"),
                    active: recSettings.showClickHighlight,
                    tint: NotchPalette.accent,
                    help: L("Hiệu ứng vòng tròn khi bấm chuột", "Show click ripple overlay")
                ) {
                    recSettings.showClickHighlight.toggle()
                }
                toggleChip(
                    symbol: "keyboard",
                    label: L("Phím", "Keys"),
                    active: recSettings.showKeystrokes,
                    tint: NotchPalette.accent,
                    help: L("Hiện tổ hợp phím bấm (cần Trợ năng)", "Show keystroke HUD (needs Accessibility)")
                ) {
                    if !recSettings.showKeystrokes && !PermissionCenter.shared.accessibilityTrusted {
                        Access.grant()
                    } else {
                        recSettings.showKeystrokes.toggle()
                    }
                }
            }
        }
    }

    private func toggleChip(
        symbol: String,
        label: String,
        active: Bool,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
            }
        }
        .buttonStyle(NotchChipStyle(selected: active, tint: tint, size: .compact))
        .help(help)
    }

    private func activeCard<Trailing: View>(
        symbol: String,
        tint: Color,
        title: String,
        detail: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(tint == .white ? Color.white.opacity(0.10) : tint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 5) {
                Spacer(minLength: 0)
                trailing()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(height: 70)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .hoverCard(tint: tint)
    }
}
