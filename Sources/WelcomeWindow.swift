// Super Notch — Màn chào lần đầu (chỉ cho người cài mới): cách mở, chọn mục hay dùng, cấp quyền.
//
// Cửa sổ macOS chuẩn (Panel, không đổi cỡ), 3 bước có Quay lại / Tiếp và chấm trang.
// Nút dùng `.glassButton`, hàng bấm dùng `WindowRowButtonStyle`; chuyển động chỉ qua `HoverAnim`.

import AppKit
import SwiftUI

// MARK: - Luật hiện màn chào (hàm thuần, có kiểm thử)

enum WelcomeFlow {
    /// Cùng phép thử với `loginDefaultPending`: những khoá này chưa từng được ghi nghĩa là máy mới cài.
    nonisolated static let freshInstallKeys = ["lastUpdateCheck", "tipsShown", "shelf", "notes", "defaultTab"]
    nonisolated static let shownKey = "welcomeShown"
    nonisolated static var windowTitle: String { L("Super Notch · Chào mừng", "Super Notch · Welcome") }

    nonisolated static func isFreshInstall(_ d: UserDefaults = .standard) -> Bool {
        freshInstallKeys.allSatisfy { d.object(forKey: $0) == nil }
    }

    /// Gọi đúng một lần lúc mở app, trước khi app ghi bất kỳ khoá nào ở trên.
    /// Trả true = lần này hiện màn chào (máy mới). Người đang dùng bản cũ được đánh dấu "đã xong" ngay, không bao giờ thấy.
    nonisolated static func claimFirstRun(_ d: UserDefaults = .standard) -> Bool {
        if d.object(forKey: shownKey) != nil { return false }
        let fresh = isFreshInstall(d)
        d.set(true, forKey: shownKey)
        return fresh
    }
}

// MARK: - Trạng thái các bước

@MainActor
final class WelcomeModel: ObservableObject {
    static let shared = WelcomeModel()
    static let stepCount = 3

    @Published var step = 0
    private var monitoring = false

    func next() { step = min(step + 1, Self.stepCount - 1) }
    func back() { step = max(step - 1, 0) }
    func reset() {
        step = 0
        setMonitoring(false)
    }

    /// Chỉ dò trạng thái quyền lúc đang ở bước 3 và cửa sổ còn mở (bật / tắt cân bằng nhau dù gọi nhiều lần).
    func setMonitoring(_ on: Bool) {
        guard monitoring != on else { return }
        monitoring = on
        PermissionCenter.shared.setInteractiveMonitoring(on)
    }
}

// MARK: - Dữ liệu 6 thẻ chọn mục

struct WelcomeChoice: Identifiable {
    let tab: Tab
    let symbol: String
    let title: String
    let blurb: String
    var id: String { tab.rawValue }

    static var all: [WelcomeChoice] {
        [
            WelcomeChoice(tab: .clipboard, symbol: "doc.on.clipboard",
                          title: L("File & Bộ nhớ tạm", "Files & Clipboard"),
                          blurb: L("Giữ file bạn kéo vào và mọi thứ bạn vừa copy.",
                                   "Keeps files you drop in and what you copy.")),
            WelcomeChoice(tab: .capture, symbol: Tab.capture.symbol,
                          title: Tab.capture.title,
                          blurb: L("Chụp hoặc quay màn hình rồi chú thích ngay.",
                                   "Take a screenshot or record, then mark it up.")),
            WelcomeChoice(tab: .notes, symbol: Tab.notes.symbol,
                          title: Tab.notes.title,
                          blurb: L("Ghi nhanh một ý và xem lịch họp hôm nay.",
                                   "Jot a quick note and see today's meetings.")),
            WelcomeChoice(tab: .timer, symbol: Tab.timer.symbol,
                          title: Tab.timer.title,
                          blurb: L("Hẹn giờ, Pomodoro và nhắc nghỉ mắt.",
                                   "Timers, Pomodoro and eye-break reminders.")),
            WelcomeChoice(tab: .translate, symbol: Tab.translate.symbol,
                          title: Tab.translate.title,
                          blurb: L("Bôi đen chữ ở app nào cũng dịch được.",
                                   "Select text in any app and translate it.")),
            WelcomeChoice(tab: .windows, symbol: Tab.windows.symbol,
                          title: L("Cửa sổ & Màn hình", "Windows & Display"),
                          blurb: L("Xếp cửa sổ gọn gàng, chỉnh độ sáng màn hình.",
                                   "Snap windows into place and adjust brightness.")),
        ]
    }
}

/// Một quyền trong bước 3, kèm một câu nói rõ vì sao cần.
struct WelcomePermission: Identifiable {
    let kind: PermissionKind
    let why: String
    var id: String { kind.rawValue }

    static var all: [WelcomePermission] {
        [
            WelcomePermission(kind: .accessibility,
                              why: L("Để dịch chữ bạn bôi đen, xếp cửa sổ và cắt dán file.",
                                     "To translate selected text, arrange windows and cut and paste files.")),
            WelcomePermission(kind: .screenRecording,
                              why: L("Để chụp và quay màn hình.",
                                     "To take screenshots and record your screen.")),
            WelcomePermission(kind: .calendar,
                              why: L("Để hiện lịch họp hôm nay và báo trước giờ họp.",
                                     "To show today's meetings and warn you before they start.")),
        ]
    }

    var title: String {
        switch kind {
        case .accessibility: return L("Trợ năng", "Accessibility")
        case .screenRecording: return L("Ghi màn hình", "Screen Recording")
        case .calendar: return L("Lịch", "Calendar")
        default: return kind.title
        }
    }
}

// MARK: - Cửa sổ

struct WelcomeView: View {
    @ObservedObject private var flow = WelcomeModel.shared
    @ObservedObject private var perms = PermissionCenter.shared
    @AppStorage("defaultTab") private var defaultTab = "last"
    @State private var illustrationOpen: Bool

    /// Bản chụp thử tắt dò quyền và chuyển động để ảnh ra giống nhau mỗi lần.
    var liveMonitoring = true
    var animates = true

    init(liveMonitoring: Bool = true, animates: Bool = true, illustrationOpen: Bool = false) {
        self.liveMonitoring = liveMonitoring
        self.animates = animates
        _illustrationOpen = State(initialValue: illustrationOpen)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                switch flow.step {
                case 0: stepOpen.transition(stepTransition)
                case 1: stepPick.transition(stepTransition)
                default: stepPermissions.transition(stepTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
        }
        .padding(.horizontal, 36)
        .padding(.top, 44)
        .padding(.bottom, 22)
        .frame(width: 560, height: 440)
        .animation(animates ? HoverAnim.layout : nil, value: flow.step)
        .onChange(of: flow.step) { _, step in
            if liveMonitoring { flow.setMonitoring(step == WelcomeModel.stepCount - 1) }
        }
        .onDisappear { flow.setMonitoring(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.title == WelcomeFlow.windowTitle { flow.setMonitoring(false) }
        }
    }

    private var stepTransition: AnyTransition {
        animates ? .opacity.combined(with: .offset(x: 14)) : .identity
    }

    // MARK: Khung chung

    private func header(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(0..<WelcomeModel.stepCount, id: \.self) { i in
                    Capsule()
                        .fill(i == flow.step ? Color.accentColor : Color.primary.opacity(0.18))
                        .frame(width: i == flow.step ? 18 : 7, height: 7)
                }
            }
            .animation(animates ? HoverAnim.layout : nil, value: flow.step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Bước \(flow.step + 1) trên \(WelcomeModel.stepCount)",
                                  "Step \(flow.step + 1) of \(WelcomeModel.stepCount)"))

            HStack {
                Button(L("Quay lại", "Back")) { flow.back() }
                    .glassButton()
                    .opacity(flow.step == 0 ? 0 : 1)
                    .disabled(flow.step == 0)
                Spacer(minLength: 0)
                primaryButton
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var primaryButton: some View {
        if flow.step == 0 {
            Button(L("Tiếp", "Next")) { flow.next() }
                .glassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
        } else if flow.step == 1 {
            Button(hasChoice ? L("Tiếp", "Next") : L("Bỏ qua", "Skip")) { flow.next() }
                .glassButton(prominent: hasChoice)
                .keyboardShortcut(.defaultAction)
        } else {
            let allGranted = WelcomePermission.all.allSatisfy { perms.state(for: $0.kind).isGranted }
            Button(allGranted ? L("Xong", "Done") : L("Để sau", "Later")) { AppDelegate.shared?.closeWelcome() }
                .glassButton(prominent: allGranted)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var hasChoice: Bool {
        WelcomeChoice.all.contains { $0.tab.rawValue == defaultTab }
    }

    // MARK: Bước 1: cách mở

    private var stepOpen: some View {
        VStack(spacing: 12) {
            WelcomeMacIllustration(open: illustrationOpen, animates: animates)
                .frame(width: 280, height: 160)
                .task {
                    guard animates else { return }
                    // Con trỏ lên tai thỏ, bảng thả xuống, rồi thu lại: lặp để người xem hiểu cách mở.
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        illustrationOpen = true
                        try? await Task.sleep(nanoseconds: 2_600_000_000)
                        illustrationOpen = false
                    }
                }
            header(L("Mở Super Notch từ tai thỏ", "Open Super Notch from the notch"),
                   L("Mac không có tai thỏ thì rê lên giữa mép trên màn hình.",
                     "On a Mac without a notch, move up to the middle of the top edge."))
            VStack(spacing: 6) {
                if Prefs.openMode != .hotkey {
                    Text(L("Rê chuột lên tai thỏ", "Move your pointer up to the notch"))
                        .font(.system(size: 13, weight: .semibold))
                }
                shortcutLine
            }
            Button {
                AppDelegate.shared?.tryNotchFromWelcome()
            } label: {
                Label(L("Thử ngay", "Try it now"), systemImage: "cursorarrow.rays")
            }
            .glassButton()
            .padding(.top, 2)
        }
    }

    /// Phím tắt thật của người dùng (có thể đã đổi trong Cài đặt): từ mục đầu tới mục cuối.
    @ViewBuilder
    private var shortcutLine: some View {
        let combos = Self.openShortcuts()
        if let first = combos.first {
            HStack(spacing: 6) {
                Text(Prefs.openMode == .hotkey ? L("Bấm", "Press") : L("hoặc bấm", "or press"))
                KeyCap(text: first)
                if let last = combos.last, last != first {
                    Text(L("đến", "to"))
                    KeyCap(text: last)
                }
                Text(L("để mở thẳng từng mục", "to jump straight to a section"))
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
        }
    }

    @MainActor
    static func openShortcuts() -> [String] {
        Tab.permanentTabs.compactMap { tab in
            guard FeatureCenter.shared.isEnabled(tab: tab),
                  let action = HotAction(rawValue: tab.rawValue), HotkeyCenter.isEnabled(action) else { return nil }
            return HotkeyCenter.combo(action)?.display
        }
    }

    // MARK: Bước 2: chọn mục hay dùng

    private var stepPick: some View {
        VStack(spacing: 14) {
            header(L("Bạn hay dùng gì nhất?", "What do you use most?"),
                   L("Chọn một mục để nó mở đầu tiên mỗi lần bạn rê chuột lên tai thỏ. Bỏ qua cũng được, đổi sau trong Cài đặt.",
                     "Pick one and it opens first each time you hover the notch. You can skip this and change it later in Settings."))
            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(WelcomeChoice.all) { choice in
                    let selected = defaultTab == choice.tab.rawValue
                    Button {
                        defaultTab = selected ? "last" : choice.tab.rawValue
                    } label: {
                        WelcomeChoiceCard(choice: choice, selected: selected)
                    }
                    .buttonStyle(WindowRowButtonStyle(cornerRadius: 12))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Bước 3: quyền

    private var stepPermissions: some View {
        VStack(spacing: 14) {
            header(L("Cấp vài quyền khi cần", "Allow a few things when you need them"),
                   L("Không cấp cũng không sao, các mục khác vẫn dùng được. Cấp sau ở Cài đặt.",
                     "Skipping is fine, everything else still works. You can allow them later in Settings."))
            VStack(spacing: 8) {
                ForEach(WelcomePermission.all) { item in
                    permissionRow(item)
                }
            }
        }
        .onAppear {
            if liveMonitoring { flow.setMonitoring(true) }
        }
    }

    private func permissionRow(_ item: WelcomePermission) -> some View {
        let granted = perms.state(for: item.kind).isGranted
        return HStack(spacing: 12) {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.accentColor.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13, weight: .semibold))
                Text(item.why)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Label(L("Đã cấp", "Allowed"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.positive)
                    .lineLimit(1)
                    .fixedSize()
            } else {
                Text(L("Chưa cấp", "Not yet"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NotchPalette.warning)
                    .lineLimit(1)
                    .fixedSize()
                Button(L("Cấp quyền", "Allow")) {
                    PermissionCenter.shared.request(kind: item.kind, collapseNotch: false)
                }
                .glassButton()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .softCard(cornerRadius: 14)
    }
}

// MARK: - Thẻ chọn mục

private struct WelcomeChoiceCard: View {
    let choice: WelcomeChoice
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: choice.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(height: 22)
            Text(choice.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(choice.blurb)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

/// Phím tắt vẽ như một phím bấm nhỏ.
private struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
    }
}

// MARK: - Hình minh hoạ: MacBook có tai thỏ

private struct WelcomeMacIllustration: View {
    let open: Bool
    let animates: Bool

    private let bezel = Color(white: 0.10)

    var body: some View {
        ZStack(alignment: .top) {
            // Thân máy
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(bezel)
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.52, blue: 0.86), Color(red: 0.62, green: 0.42, blue: 0.80)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .padding(6)
                    // Vài cửa sổ mờ phía sau cho giống màn hình thật
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 96, height: 60)
                        .offset(x: -52, y: 84)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 86, height: 50)
                        .offset(x: 56, y: 76)
                    notchAndPanel
                    cursor
                }
                .frame(width: 252, height: 146)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.58)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 292, height: 8)
            }
        }
        .animation(animates ? HoverAnim.layout : nil, value: open)
    }

    /// Tai thỏ đen ở giữa mép trên; khi mở thì thả xuống thành một bảng nhỏ có vài biểu tượng.
    private var notchAndPanel: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: open ? 16 : 7, bottomTrailingRadius: open ? 16 : 7)
            .fill(Color.black)
            .frame(width: open ? 176 : 50, height: open ? 70 : 13)
            .overlay(alignment: .top) {
                if open {
                    VStack(spacing: 8) {
                        HStack(spacing: 9) {
                            ForEach(0..<5, id: \.self) { i in
                                Circle()
                                    .fill(i == 2 ? Color.accentColor : Color.white.opacity(0.28))
                                    .frame(width: 11, height: 11)
                            }
                        }
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.20)).frame(width: 130, height: 6)
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.12)).frame(width: 100, height: 6)
                    }
                    .padding(.top, 15)
                    .transition(.opacity)
                }
            }
    }

    private var cursor: some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 19, weight: .regular))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 1.5, x: 0.5, y: 1)
            .offset(x: open ? 14 : 78, y: open ? 5 : 100)
    }
}

// MARK: - Nối với AppDelegate

extension AppDelegate {
    /// Mở màn chào từ đầu (lần đầu cài, hoặc người dùng bấm "Xem lại màn chào" trong Mẹo dùng).
    func showWelcome(attention: Bool = false) {
        controller.collapse(restoreFocus: false)
        WelcomeModel.shared.reset()
        welcomePanel.show(attention: attention)
    }

    func closeWelcome() {
        WelcomeModel.shared.setMonitoring(false)
        welcomePanel.close()
    }

    /// Nút "Thử ngay": mở tai thỏ thật y như bấm phím tắt, để người mới thấy nó trông thế nào.
    func tryNotchFromWelcome() {
        if model.hidden { toggleHidden() }
        controller.expand(tab: nil, byKeyboard: true)
    }
}
