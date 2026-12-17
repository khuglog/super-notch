// Super Notch — Vòng đời việc chạy ngầm theo khối chức năng (spec §6.1, §6.4).
//
// - Khối tắt thì dừng hẳn việc ngầm của nó (tiến trình, hẹn giờ, observer, event tap, hỏi định kỳ) để đỡ pin;
//   bật lại thì chạy lại ngay, không cần mở lại app. Dữ liệu và cài đặt riêng của khối không bao giờ bị xoá.
// - Lúc mở app, các dịch vụ tự đọc `FeatureCenter` trong `init` / `setup` nên khối đang tắt không chạy dù chỉ một chút.
//   `install()` chỉ cần gọi một lần ở cuối `applicationDidFinishLaunching`: nó áp dụng lại toàn bộ cho chắc
//   (mọi start / stop đều gọi lại được nhiều lần) rồi theo dõi thay đổi.
// - Handoff không thuộc khối nào: theo công tắc tổng `Prefs.handoffEnabled` (khoá UserDefaults "handoffEnabled").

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
        // Công tắc Handoff, "Chép qua Handoff" và "Đồng bộ ảnh chụp hệ thống" (quyết định có cần hỏi bộ nhớ tạm không).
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
        case .capture, .notes, .translate, .timer, .windows, .display, .system, .cleaner:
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

    // MARK: Handoff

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
    }
}
