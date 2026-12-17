// Super Notch — Vòng đời việc chạy ngầm theo khối chức năng (spec §6.1, §6.4).
//
// - Khối tắt thì dừng hẳn việc ngầm của nó (tiến trình, hẹn giờ, observer, event tap, hỏi định kỳ) để đỡ pin;
//   bật lại thì chạy lại ngay, không cần mở lại app. Dữ liệu và cài đặt riêng của khối không bao giờ bị xoá.
// - Lúc mở app, các dịch vụ tự đọc `FeatureCenter` trong `init` / `setup` nên khối đang tắt không chạy dù chỉ một chút.
//   `install()` chỉ cần gọi một lần ở cuối `applicationDidFinishLaunching`: nó áp dụng lại toàn bộ cho chắc
//   (mọi start / stop đều gọi lại được nhiều lần) rồi theo dõi thay đổi.
// - Handoff không thuộc khối nào: theo công tắc tổng `Prefs.handoffEnabled` (khoá UserDefaults "handoffEnabled").
// - Chấm ghi âm theo `showRecording`, theo dõi tệp thừa khi xoá ứng dụng theo khối Dọn dẹp + `cleaner.watchAppTrashLeftovers`.

import AppKit
import Combine

@MainActor
enum FeatureLifecycle {
    private static var subs: Set<AnyCancellable> = []
    /// Bộ khối đã áp dụng lần gần nhất (nil = chưa áp dụng lần nào).
    private static var applied: Set<Feature>?
    /// Trạng thái công tắc Handoff đã áp dụng lần gần nhất.
    private static var handoffApplied: Bool?

    static func install() {
        guard subs.isEmpty else { return }
        sync()
        // `$enabled` phát TRƯỚC khi gán: hoãn sang nhịp main kế tiếp để các dịch vụ đọc `FeatureCenter` thấy giá trị mới.
        FeatureCenter.shared.$enabled
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { sync() } }
            .store(in: &subs)
        // Công tắc Handoff, "Chép qua Handoff" và "Đồng bộ ảnh chụp hệ thống" (quyết định có cần hỏi bộ nhớ tạm không),
        // "Chấm ghi âm" và "Tệp thừa khi xoá ứng dụng".
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { prefsChanged() } }
            .store(in: &subs)
    }

    /// Áp dụng những khối đổi trạng thái so với lần trước (lần đầu: mọi khối).
    private static func sync() {
        let now = FeatureCenter.shared.enabled
        let prev = applied
        applied = now
        for f in Feature.allCases where prev.map({ $0.contains(f) != now.contains(f) }) ?? true {
            apply(f, on: now.contains(f))
        }
        prefsChanged()
    }

    /// Chạy / dừng việc ngầm của một khối. Gọi lại với cùng trạng thái vẫn an toàn.
    static func apply(_ f: Feature, on: Bool) {
        switch f {
        case .media: on ? startMedia() : stopMedia()
        case .shelf: on ? startShelf() : stopShelf()
        case .clipboard: on ? startClipboard() : stopClipboard()
        case .capture: on ? startCapture() : stopCapture()
        case .notes: on ? startNotes() : stopNotes()
        case .translate: on ? startTranslate() : stopTranslate()
        case .timer: on ? startFocus() : stopFocus()
        case .windows: on ? startWindows() : stopWindows()
        case .display: on ? DisplayManager.shared.start() : DisplayManager.shared.tearDown()
        case .cleaner: on ? startCleaner() : stopCleaner()
        case .system:
            // Hệ thống không có việc ngầm: đồng hồ CPU / RAM / mạng (`SystemMonitor`) chỉ chạy khi đang mở mục,
            // mục ẩn đi thì `onDisappear` đã dừng nó. Pin / Bluetooth là lõi, không thuộc khối này.
            break
        }
        // Khối Chụp & Quay cũng quyết định bộ nhớ tạm có cần hỏi không (ảnh chụp hệ thống).
        ClipboardWatcher.shared?.updatePolling()
    }

    // MARK: Nhạc

    private static func startMedia() {
        MediaHub.shared?.setActive(true)
        MediaWatcher.shared?.start()
        AppMusicBridge.shared?.start()
    }

    /// Dừng tiến trình perl, gỡ observer + hẹn giờ 5 s / 20 s của Music / Spotify, đóng trình phát nổi,
    /// xoá bài đang phát (kéo theo dừng tải lời bài hát / bài kế tiếp).
    private static func stopMedia() {
        MediaWatcher.shared?.stop()
        AppMusicBridge.shared?.stop()
        FloatingPlayerController.shared.close()
        MediaHub.shared?.setActive(false)
    }

    // MARK: Kệ file

    private static func startShelf() {
        DownloadWatcher.shared.refresh()
        FileCutMove.shared.start()
    }

    /// Thôi nghe thư mục Tải về, gỡ tap ⌘X/⌘V và 2 observer. File trên Kệ giữ nguyên.
    private static func stopShelf() {
        DownloadWatcher.shared.refresh()
        FileCutMove.shared.stop()
    }

    // MARK: Bộ nhớ tạm

    private static func startClipboard() {
        ClipboardWatcher.shared?.setHistoryEnabled(true)
        PasteStack.shared.refresh()
        DirectPasteController.shared.setup()
    }

    /// Thôi ghi lịch sử (vẫn hỏi bộ nhớ tạm nếu Chụp & Quay hay Handoff cần), dừng Copy liên tục và phần nghe ⌃ hai lần,
    /// gỡ observer dán thẳng, đóng bảng nổi, khoá Riêng tư. Lịch sử và mục ghim giữ nguyên.
    private static func stopClipboard() {
        ClipboardWatcher.shared?.setHistoryEnabled(false)
        PasteStack.shared.stop(.quit)
        PasteStack.shared.refresh()
        DirectPasteController.shared.stop()
        FloatingClipboardPanelController.shared.close()
        PrivateVault.shared.lock()
    }

    // MARK: Chụp & Quay

    private static func startCapture() {
        SystemScreenshotWatcher.shared.start()
    }

    /// Thôi theo dõi ảnh chụp hệ thống. Đang quay thì dừng và lưu như bấm Dừng; chưa quay thật (đếm ngược / chuẩn bị) thì huỷ
    /// sạch; đếm ngược chụp thì huỷ; đóng mọi lớp phủ đang mở qua nhánh huỷ sẵn có (khung chọn vùng / cửa sổ cho chụp,
    /// OCR và quay, chụp cuộn, thước đo); đóng khung Webcam nổi (camera) nếu đang mở.
    /// Ống hút màu (`NSColorSampler`) không đóng được từ code: `ColorPick` bỏ qua màu chọn được khi khối đã tắt.
    private static func stopCapture() {
        SystemScreenshotWatcher.shared.stop()
        ScreenRecorderEngine.shared.stopForFeatureOff()
        if CaptureEngine.shared.countdownRemaining > 0 { CaptureEngine.shared.cancelCountdown() }
        CaptureSelectionOverlay.cancelActive()
        ScrollingCaptureController.shared.cancel()
        ScreenMeasureOverlay.shared.close()
        WebcamOverlayController.shared.hide()
    }

    // MARK: Ghi chú & Lịch

    private static func startNotes() {
        NotesSyncManager.shared.start()
        CalendarReminderStore.shared.setup()
    }

    /// Gỡ observer + hẹn giờ hỏi Apple Notes, gỡ observer lịch + hẹn giờ báo họp. Ghi chú, lịch, cài đặt giữ nguyên.
    /// Ghi chú đang chờ Hoàn tác (6 giây) được xoá thật ngay, đúng như người dùng đã chọn xoá.
    private static func stopNotes() {
        NotesSyncManager.shared.stop(flushPendingDelete: true)
        CalendarReminderStore.shared.stop()
    }

    // MARK: Dịch nhanh

    /// Đọc lại tuỳ chọn nút nổi khi bôi đen (`selectionAssistEnabled`).
    private static func startTranslate() {
        SelectionAssistController.shared.setup()
    }

    /// Gỡ monitor chuột / phím của nút nổi khi bôi đen. Chụp chữ (OCR) vẫn chép chữ, chỉ không mở Dịch.
    private static func stopTranslate() {
        SelectionAssistController.shared.stop()
    }

    // MARK: Tập trung

    private static func startFocus() {
        EyeBreakEngine.shared.setup()
    }

    /// Hẹn giờ về 0 (không còn thông báo hết giờ), dừng Pomodoro, gỡ nhịp đếm + observer Nghỉ mắt, dừng Giữ thức.
    /// Đang thuyết trình thì Chế độ Thuyết trình (lõi) nhận phần giữ thức, thoát thuyết trình mới tắt.
    private static func stopFocus() {
        TimerEngine.shared?.reset()
        PomodoroEngine.shared.stop()
        EyeBreakEngine.shared.stop()
        if PresentationModeController.shared.isActive {
            PresentationModeController.shared.adoptKeepAwake()
        } else {
            PowerManager.shared.stopKeepAwake()
        }
    }

    // MARK: Cửa sổ

    /// `WindowDragSnapController.isEnabled` đọc khối Cửa sổ nên bật lại là chạy, không cần làm gì thêm.
    private static func startWindows() {}

    /// Đóng khay thả đang mở. Từ giờ mỗi lần bấm chuột không hỏi danh sách cửa sổ (`isEnabled` = false).
    private static func stopWindows() {
        WindowDragSnapController.shared.cancel()
    }

    // MARK: Dọn dẹp

    /// Chỉ theo dõi Thùng rác khi tuỳ chọn `cleaner.watchAppTrashLeftovers` cũng bật (`refresh()` đọc cả hai).
    private static func startCleaner() {
        AppTrashLeftoverWatcher.shared.refresh()
    }

    /// Thôi theo dõi Thùng rác. Tuỳ chọn và dữ liệu của Dọn dẹp giữ nguyên.
    private static func stopCleaner() {
        AppTrashLeftoverWatcher.shared.stop()
    }

    // MARK: Tuỳ chọn chạy nền (Handoff, Chấm ghi âm, Tệp thừa khi xoá ứng dụng)

    private static func prefsChanged() {
        let on = Prefs.handoffEnabled
        if on != handoffApplied {
            handoffApplied = on
            if on {
                if !HandoffCenter.shared.isRunning { HandoffCenter.shared.start() }
            } else {
                HandoffCenter.shared.stop()
            }
        }
        ClipboardWatcher.shared?.updatePolling()
        // Chấm ghi âm (`showRecording`): tắt thì gỡ hẹn giờ + listener CoreAudio, bật lại thì nghe lại.
        RecordingWatcher.shared?.refresh()
        // Dọn dẹp: theo cả khối lẫn tuỳ chọn `cleaner.watchAppTrashLeftovers`.
        AppTrashLeftoverWatcher.shared.refresh()
    }
}
