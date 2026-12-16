# Bật / tắt khối chức năng + Màn chào mới — Thiết kế

Ngày: 2026-12-17 · Trạng thái: chờ duyệt

## 1. Mục đích

Mỗi người dùng một phần khác nhau của Super Notch. Cho phép **bật / tắt từng khối chức năng chính** để:
- tai thỏ gọn, chỉ còn thứ mình dùng;
- khối đã tắt **thôi chạy ngầm hoàn toàn** → tiết kiệm pin (đây là lý do chính, nên "ẩn nút nhưng vẫn chạy" là thất bại).

Kèm theo: **màn chào lần đầu làm lại** cho đẹp, chuẩn app chuyên nghiệp, có bước chọn chức năng.

## 2. Mục tiêu / Không làm / Thất bại nếu

**Mục tiêu**
- 11 khối = 11 mục tai thỏ: Nhạc, Kệ file, Bộ nhớ tạm, Chụp & Quay, Ghi chú & Lịch, Dịch nhanh, Tập trung, Cửa sổ, Màn hình, Hệ thống, Dọn dẹp. Mặc định **bật hết**.
- Nhóm thứ hai "Tính năng chạy nền" gom các công tắc chạy nền: Handoff, Chấm ghi âm, Báo mất mạng, Cuộn mượt, Thu gọn biểu tượng Thanh Menu. Bốn cái sau dùng khoá đã có (`showRecording`, `showNetwork`, `smoothScroll.enabled`, `menuBarHiderEnabled`). *(Quyết định của người thiết kế)* Handoff hiện có 4 khoá con, không có công tắc tổng → thêm khoá tổng `handoffEnabled` (mặc định true): tắt thì `HandoffCenter.stop()` (gỡ hết observer, poll Dock, KVO camera) và `ClipboardWatcher` bỏ qua clipboard từ máy khác; 4 khoá con giữ nguyên trong mục Thiết bị.
- Khối tắt: biến mất khỏi tai thỏ, thôi mọi việc ngầm, thôi phím tắt, thôi hiện ở tai thỏ thu gọn / thông báo nhỏ, thôi mở cửa sổ nổi. Bật lại có hiệu lực ngay, **không cần mở lại app**.
- Màn chào mới 4 bước (mục 7).

**Không làm**
- Không thêm công tắc cho từng tính năng con bên trong một khối (đã có trong từng mục Cài đặt).
- Không đổi số phím tắt: ⌃⇧1 luôn là Kệ file… mục tắt thì phím đó không làm gì.
- Pin & Sạc (theo dõi pin, cảnh báo sạc, biểu tượng pin Thanh Menu, pin thiết bị Bluetooth) là **lõi**, không tắt được.

**Thất bại nếu** (dù chạy được)
- Tắt một khối mà khối khác đang bật bị hỏng.
- Tắt khối làm **mất dữ liệu** (lịch sử clipboard, ghi chú, file trên kệ, cài đặt riêng của khối). Tắt chỉ dừng chạy; dữ liệu giữ nguyên.
- Khối "tắt" nhưng vẫn chạy ngầm (timer, event tap, process, theo dõi thư mục).
- Tai thỏ còn 0 mục.

## 3. Ràng buộc

- Theo AGENTS.md: dùng primitive trong `DesignSystem.swift`, chuỗi qua `L("Việt","English")`, số `.monospacedDigit()`, macOS 14+, không cảnh báo biên dịch, kiểm thử bằng `./build.sh` rồi cài vào /Applications.
- `HotAction`: id Carbon = thứ tự `allCases` → **không chèn case vào giữa**.
- Hàng cánh tai thỏ (`NotchWingLayout`) đang cứng 6 trái / 4 phải theo chỉ số trong `Tab.permanentTabs`.
- Điều kiện tai thỏ thu gọn bị viết lặp 3 nơi: `IslandView.phase` (main.swift ~982), `NotchController.compactShowing` (~5373), thứ tự ưu tiên trong `expand()` (~5679). Cả 3 phải cùng kiểm tra khối bật.

## 4. Các hướng đã cân nhắc

| Hướng | Mô tả | Đánh đổi | Kết luận |
|---|---|---|---|
| A. Chỉ ẩn | Lọc `visibleTabs` | Rẻ, nhưng **không tiết kiệm pin** — trái mục đích | Loại |
| B. Trung tâm + bật/tắt sống | `FeatureCenter` giữ trạng thái; mỗi dịch vụ có `start/stop` và tự bật/tắt khi trạng thái đổi | Phải thêm `start/stop` cho vài dịch vụ chưa có; hiệu lực ngay | **Chọn** |
| C. Chỉ khởi tạo lúc mở app | Đọc cờ ở `applicationDidFinishLaunching`, đổi thì yêu cầu mở lại app | Ít code; trải nghiệm kém, dễ để sót | Loại |

## 5. Mô hình

- `enum Feature: String, CaseIterable` trùng 11 giá trị của `Tab` (có `init(tab:)` / `tab`), cộng thông tin hiển thị: tên, icon (dùng `Tab.symbol`), một dòng mô tả "làm gì", một dòng "chạy ngầm gì khi bật" (để người dùng hiểu vì sao tắt thì đỡ pin).
- `@MainActor final class FeatureCenter: ObservableObject` (file mới `Sources/FeatureCenter.swift`):
  - Lưu `UserDefaults` khoá `feature.<raw>.enabled` (mặc định true).
  - `isEnabled(_:)`, `set(_:enabled:)`; **luôn phải còn ít nhất một khối cố định (khác Nhạc) bật** — Nhạc chỉ hiện khi đang phát nên không tính. Công tắc của khối cố định cuối cùng bị vô hiệu kèm chú thích. Bộ đếm vẫn là "x/11". *(Quyết định của người thiết kế)*
  - Phát `@Published enabled: Set<Feature>`; các dịch vụ đăng ký và tự `start()/stop()`.
  - `enabledTabs: [Tab]` theo thứ tự `Tab.permanentTabs`.
- Hàm thuần (có kiểm thử): danh sách tab hiển thị, chọn tab dự phòng (mục 6.3), chia hai cánh (mục 6.2), lọc phím tắt.

## 6. Hành vi khi tắt một khối

### 6.1 Việc ngầm phải dừng (theo rà soát mã)

| Khối | Dừng khi tắt | Ghi chú |
|---|---|---|
| Nhạc | `MediaWatcher.stop()` (tiến trình perl), `AppMusicBridge` (thêm `start/stop`: gỡ observer + poll 5 s/20 s), đóng trình phát nổi, không tải lời bài hát; ẩn nhạc ở tai thỏ thu gọn | `MediaHub` đặt `nowPlaying = nil` |
| Kệ file | `DownloadWatcher` stop, `FileCutMove` gỡ tap (+ thêm stop gỡ 2 observer), kéo file lên tai thỏ **không** tự mở Kệ | Dữ liệu kệ giữ nguyên |
| Bộ nhớ tạm | Dừng poll ghi lịch sử của `ClipboardWatcher` (giữ object vì nơi khác dùng `ignore/copyText/restore`), `PasteStack` stop, `DirectPasteController` stop, đóng bảng nổi, khoá `PrivateVault`, không toast "đã copy" | Xem 6.4 về Chụp & Quay |
| Chụp & Quay | `SystemScreenshotWatcher.stop()`, phím chụp/quay tắt | Đang quay mà tắt → dừng quay và lưu như bấm Dừng |
| Ghi chú & Lịch | `NotesSyncManager.stop()`, `CalendarReminderStore.stop()` (không báo họp, không đếm giờ họp ở tai thỏ thu gọn) | |
| Dịch nhanh | `SelectionAssistController.stop()` (nút dịch khi bôi đen), phím dịch tắt | Chụp chữ (OCR) không mở Dịch nữa; vẫn copy chữ |
| Tập trung | Hẹn giờ reset, `PomodoroEngine.stop()`, `EyeBreakEngine.stop()` (gỡ cả observer luôn cài), dừng Giữ thức | Giữ thức nằm trong PowerManager: chỉ gọi `stopKeepAwake()`, phần pin vẫn chạy |
| Cửa sổ | Phím cửa sổ tắt, kéo cửa sổ lên tai thỏ để xếp tắt | |
| Màn hình | `DisplayManager.tearDown()` (gỡ tap phím sáng, lớp phủ, màn ảo, PiP); bật lại thì `start()` | Người dùng thấy màn ảo / làm mờ biến mất: ghi rõ trong mô tả công tắc |
| Hệ thống | Chỉ ẩn mục (đồng hồ CPU vốn chỉ chạy khi mở mục) | Pin/Bluetooth là lõi |
| Dọn dẹp | `AppTrashLeftoverWatcher.stop()` | |

Sửa luôn các chỗ "tắt mà vẫn chạy" đã phát hiện: `AppTrashLeftoverWatcher` chạy dù tắt tuỳ chọn của nó; `RecordingWatcher` vẫn chạy mỗi 5 s khi tắt Chấm ghi âm (phải dừng hẳn, nghe lại khi bật).

### 6.2 Hàng cánh tai thỏ

- Tab hiển thị = `enabledTabs` (+ Nhạc khi đang phát, nếu khối Nhạc bật). Ô Nhạc ở cánh trái chỉ được giữ chỗ khi khối Nhạc bật.
- Giữ thứ tự gốc. Chia hai cánh cho **cân về số thứ trên mỗi cánh**: cánh trái = mục + ô Nhạc; cánh phải = mục + 2 nút ⚙ ⋯. Lẻ thì cánh trái hơn một. Cánh trái dồn từ mép trái, cánh phải dồn về mép phải (như hiện tại). Đủ 10 mục phải ra đúng bố cục hiện nay (6 | 4).
- Bề ngang ô vẫn tính như hiện tại (không phình to khi ít mục).
- Hiệu ứng tên mục rơi xuống / vòng sáng giữ nguyên.

### 6.3 Mở tai thỏ, phím, mặc định

- `expand()`: mục mặc định / mục lần trước đang tắt → mục bật đầu tiên. Thứ tự ưu tiên tai thỏ thu gọn bỏ qua khối tắt.
- Phím số 1–0 khi tai thỏ mở: mục tắt → không làm gì.
- `HotkeyCenter.registerAll()` không đăng ký phím của khối tắt (bảng ánh xạ phím ↔ khối: phím mở mục, phím chụp/quay, phím cửa sổ, ⌃⇧V bảng nổi clipboard, Pomodoro, Nghỉ mắt, Lịch, trình phát nổi). Đổi trạng thái khối → đăng ký lại.
- Bảng lớn (⌃⇧L): chỉ hiện các thẻ của khối bật; không còn thẻ nào thì phím không làm gì.
- Bộ chọn "Mục mở đầu tiên" trong Cài đặt chỉ liệt kê mục bật.
- Menu ⋯, mẹo dùng, ô tìm kiếm Cài đặt: mục của khối tắt vẫn tìm thấy nhưng có nhãn "Đang tắt" và nút Bật.

### 6.4 Phụ thuộc chéo

- *(Quyết định của người thiết kế)* Bộ nhớ tạm tắt: các khối khác vẫn đặt nội dung lên clipboard hệ thống như thường (Chụp & Quay `copyImage/copyText`, Đo UI, Ghi chú…) nhưng **không ghi lịch sử, không toast "đã copy"**.
- *(Quyết định của người thiết kế)* Giữ thức thuộc khối Tập trung: khi Tập trung tắt, ẩn thẻ Giữ thức trong popover pin Thanh Menu và trong Cài đặt Pin; Chế độ Thuyết trình (lõi) vẫn tự giữ thức như hiện nay vì đó là một phần của nó.
- *(Quyết định của người thiết kế)* Phím không thuộc khối nào: `toggleHidden` và `togglePresentationMode` là lõi; `toggleMenuBarHider` theo công tắc "Thu gọn Thanh Menu"; `library` (⌃⇧L) chạy khi còn ít nhất một trong Kệ file / Bộ nhớ tạm / Ghi chú / Dịch bật. Mọi lối vào khác (menu ⋯, popover, Cài đặt) tới một khối đang tắt: ẩn, hoặc hiện kèm nhãn "Đang tắt" + nút Bật — không được khởi động việc của khối đó.

- Chụp & Quay đồng bộ ảnh chụp hệ thống qua clipboard: khi Bộ nhớ tạm tắt mà Chụp & Quay bật (và đồng bộ ảnh hệ thống bật), `ClipboardWatcher` vẫn đọc ảnh chụp hệ thống cho Chụp & Quay nhưng **không ghi lịch sử**.
- Handoff (nhóm chạy nền) không phụ thuộc khối nào.

## 7. Giao diện

### 7.1 Cài đặt → mục mới "Chức năng" (đầu nhóm Chung)

```
 Chức năng                                         Đang bật 9/11
 Tắt bớt những gì bạn không dùng: tai thỏ gọn hơn, Mac đỡ tốn pin.
 ┌──────────────────────────┐ ┌──────────────────────────┐
 │ [♫] Nhạc            (●)  │ │ [▤] Kệ file         (●)  │
 │ Điều khiển nhạc, lời bài │ │ Giữ file kéo vào…        │
 │ Chạy ngầm: theo dõi bài  │ │ Chạy ngầm: theo dõi tải  │
 └──────────────────────────┘ └──────────────────────────┘
 … 11 thẻ, lưới 2 cột · thẻ tắt mờ đi
 TÍNH NĂNG CHẠY NỀN
 Handoff (●) · Chấm ghi âm (●) · Báo mất mạng (●) · Cuộn mượt (○) · Thu gọn Thanh Menu (○)
```
- Thẻ dùng `.hoverCard`/`softCard` + `Toggle` chuẩn; bấm cả thẻ cũng bật/tắt.
- Mục Cài đặt riêng của khối đang tắt: dải thông báo đầu trang "Chức năng này đang tắt" + nút **Bật**.
- Thêm vào chỉ mục tìm kiếm Cài đặt.

### 7.2 Màn chào lần đầu (làm lại)

Cửa sổ 720 × 540, không đổi cỡ, nền trong suốt kiểu macOS, chuyển bước trượt nhẹ (`HoverAnim.layout`, tôn trọng Giảm chuyển động). Thanh tiến trình trên cùng là 4 nhãn bước có vạch nối (thay cho chấm), bước hiện tại tô màu nhấn. Chân trang: Quay lại (trái) · nút chính (phải, `.glassButton(prominent:)`, phím Enter).

```
 ① Chào mừng ── ② Chức năng ── ③ Quyền ── ④ Sẵn sàng
```

1. **Chào mừng** — biểu tượng app lớn có quầng sáng mờ màu nhấn phía sau, tiêu đề "Chào mừng đến với Super Notch", một dòng giới thiệu, hình minh hoạ MacBook có tai thỏ (đang có, giữ hoạt ảnh), dòng "Rê chuột lên tai thỏ hoặc bấm ⌃⇧1–0", nút "Thử ngay". Nút chính: **Bắt đầu**.
2. **Chọn chức năng** — "Chọn những gì bạn cần" / "Tắt bớt để app nhẹ và đỡ tốn pin. Đổi lại bất cứ lúc nào trong Cài đặt." Hàng chip gợi ý: **Đầy đủ** (11) · **Gọn nhẹ** (Kệ file, Bộ nhớ tạm, Chụp & Quay, Tập trung) · tự chọn. Lưới 4 cột thẻ nhỏ: ô icon tròn góc có nền màu nhấn nhạt, tên, mô tả 1 dòng, dấu tick góc phải; thẻ bỏ chọn mờ và tick rỗng. Bộ đếm "Đã chọn 9/11" (`.monospacedDigit()`). Không cho bỏ chọn thẻ cuối.
3. **Quyền** — chỉ liệt kê quyền mà khối đã chọn cần (Trợ năng: Dịch nhanh / Cửa sổ / Kệ file cắt-dán / Bộ nhớ tạm dán thẳng; Ghi màn hình: Chụp & Quay; Lịch: Ghi chú & Lịch). Hàng quyền như hiện tại. Không cần quyền nào → trạng thái trống "Không cần cấp quyền nào cho lựa chọn của bạn".
4. **Sẵn sàng** — dấu tick lớn nảy nhẹ, "Mọi thứ đã sẵn sàng", hàng chip các khối đã bật, 3 dòng mẹo (rê lên tai thỏ · kéo file vào tai thỏ · ⌃⇧ số), nút **Mở thử tai thỏ** và nút chính **Xong**.

- Người nâng cấp từ bản cũ: mọi khối bật, không thấy màn chào (giữ luật `WelcomeFlow.claimFirstRun`).
- Bước "Mục mở đầu tiên" cũ bỏ khỏi màn chào (vẫn có trong Cài đặt, mặc định "lần trước").
- Lựa chọn ở bước 2 ghi vào `FeatureCenter` khi bấm Tiếp (đóng giữa chừng = giữ mặc định bật hết).
- "Xem lại màn chào" (trong Mẹo dùng) mở lại đủ 4 bước, bước 2 hiện trạng thái hiện tại.

## 8. Kiểm thử

- *(Quyết định của người thiết kế)* Repo không có test target; như các lần trước, logic thuần đặt trong file chỉ dùng Foundation/CoreGraphics (không `L()`, không SwiftUI) để biên dịch riêng bằng `swiftc` cùng một file kiểm thử trong thư mục tạm. `NotchWingLayout` nhận danh sách tab/số lượng thay vì tự đọc `Tab.permanentTabs`.
- Kiểm thử thuần: chia cánh với n = 1…10 mục (± Nhạc), n = 10 ra đúng bố cục cũ; chọn tab dự phòng; lọc phím theo khối; không tắt được khối cuối; preset Gọn nhẹ.
- Thủ công: tắt từng khối → mục biến mất, phím không chạy, `top`/`sample` không còn việc ngầm của khối; bật lại chạy ngay; dữ liệu còn nguyên. Đo CPU/idle wakeups trước–sau khi tắt Nhạc + Bộ nhớ tạm + Dọn dẹp.
- Ảnh chụp màn chào 4 bước, sáng/tối, tiếng Việt/Anh, Giảm chuyển động.

## 9. Để người làm tự quyết

Tên hàm/file cụ thể ngoài `FeatureCenter`; cách nối Combine; câu chữ mô tả từng thẻ (giữ ngắn, song ngữ); chi tiết hoạt ảnh trong giới hạn `HoverAnim`.
