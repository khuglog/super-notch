import SwiftUI

// MARK: - Hình học hai cánh tai thỏ (hàm thuần, có kiểm thử)

/// Hàng 1 của header: dải đen hai bên tai thỏ chứa các mục, xếp như thanh menu của macOS:
/// cánh trái đi từ mép trái vào (mục 1–6, rồi Nhạc khi đang phát), cánh phải dồn về mép phải (mục 7–0 | ⚙ ⋯).
/// Mỗi bên 6 thứ nên hai cánh cân nhau; khoảng trống (nếu có) nằm sát tai thỏ.
/// Mọi con số nằm ở đây để tính một lần: ô mục rộng đều nhau, vừa khít từ tai thỏ 126 đến 230 pt.
struct NotchWingLayout: Equatable {
    static let sidePadding: CGFloat = 16
    static let notchGap: CGFloat = 8
    static let maxSlot: CGFloat = 36
    static let minSlot: CGFloat = 28
    /// Chỗ dành cho ⚙ và ⋯ ở cuối cánh phải (2 ô 30 pt + khe).
    static let utilityReserve: CGFloat = 62
    static let utilityWidth: CGFloat = 30
    /// Khe có vạch mảnh giữa mục cuối của cánh phải và ⚙ (tách mục với nút của app).
    static let utilityGap: CGFloat = 9
    /// Vòng tròn nhìn thấy của một mục / nút; ô bấm thì rộng cả ô × cao cả dải.
    static let circle: CGFloat = 26
    static let glyphSymbol: CGFloat = 13
    static let glyphBox: CGFloat = 18
    static let pillHeight: CGFloat = 28
    /// Lề trái của dòng tiêu đề mục ở hàng 2 (icon thẳng hàng với nội dung bên dưới).
    static let headingLead: CGFloat = 2
    /// Số mục cố định ở cánh trái (1–6) và cánh phải (7–0). Cánh trái có thêm một ô cho Nhạc.
    static let leftTabs = 6
    static let rightTabs = 4
    static let leftSlots = leftTabs + 1

    let expandedWidth: CGFloat
    /// Bề ngang tai thỏ thật (bỏ qua khi không có tai thỏ).
    let notchWidth: CGFloat
    let physical: Bool
    let stripHeight: CGFloat

    private var gap: CGFloat { physical ? Self.notchGap : 0 }
    private var cut: CGFloat { physical ? notchWidth : 0 }
    /// Bề ngang mỗi cánh: từ lề nội dung tới sát tai thỏ (cách 8 pt), hoặc tới giữa nếu không có tai thỏ.
    var wing: CGFloat { (expandedWidth - cut) / 2 - Self.sidePadding - gap }
    /// Bề ngang ⚙ ⋯ cùng khe vạch ngăn ở cuối cánh phải.
    var utilityBlock: CGFloat { Self.utilityGap + Self.utilityReserve }
    var slot: CGFloat {
        min(Self.maxSlot, wing / CGFloat(Self.leftSlots), (wing - utilityBlock) / CGFloat(Self.rightTabs))
    }
    /// Khoảng giữa hai cánh (tai thỏ + hai khe).
    var centerGap: CGFloat { cut + 2 * gap }
    var contentWidth: CGFloat { expandedWidth - 2 * Self.sidePadding }
    /// Khe giữa dải cánh và hàng tiêu đề.
    var rowGap: CGFloat { physical ? 4 : 3 }
    var height: CGFloat { stripHeight + rowGap + Self.pillHeight }

    var fits: Bool {
        slot >= Self.minSlot
            && CGFloat(Self.leftSlots) * slot <= wing + 0.001
            && CGFloat(Self.rightTabs) * slot + utilityBlock <= wing + 0.001
            && 2 * wing + centerGap <= contentWidth + 0.001
    }

    static func isLeft(_ t: Tab) -> Bool {
        t == .media || (Tab.permanentTabs.firstIndex(of: t) ?? 0) < leftTabs
    }

    /// Thứ tự trên cánh trái: các mục cố định rồi mới tới Nhạc (Nhạc hiện ra ở phía tai thỏ nên không mục nào dịch chỗ).
    static func leftOrder(_ tabs: [Tab]) -> [Tab] {
        tabs.filter { isLeft($0) && $0 != .media } + tabs.filter { $0 == .media }
    }

    static func rightOrder(_ tabs: [Tab]) -> [Tab] {
        tabs.filter { !isLeft($0) }
    }

    /// Mép trái của ô mục, đo từ mép trái vùng nội dung.
    func slotLeft(_ t: Tab) -> CGFloat {
        if t == .media { return CGFloat(Self.leftTabs) * slot }
        let p = Tab.permanentTabs.firstIndex(of: t) ?? 0
        if p < Self.leftTabs { return CGFloat(p) * slot }
        let rightStart = contentWidth - utilityBlock - CGFloat(Self.rightTabs) * slot
        return rightStart + CGFloat(p - Self.leftTabs) * slot
    }

    /// Tâm icon của mục: luôn ở ô của nó trên cánh (mục đang xem chỉ sáng lên tại chỗ, không bay đi đâu).
    func glyphCenter(_ t: Tab) -> CGPoint {
        CGPoint(x: slotLeft(t) + slot / 2, y: stripHeight / 2)
    }

    /// Góc trên-trái khung tên mục (cao `pillHeight`). Mục đang xem: đầu hàng tiêu đề.
    /// Mục khác: nấp ngay tại icon của nó trên cánh (thu nhỏ, trong suốt), nên khi bấm, tên "rơi" từ icon xuống hàng 2,
    /// còn tên của mục vừa rời thì thu về icon của nó.
    func titleOrigin(_ t: Tab, selected: Bool) -> CGPoint {
        if selected { return CGPoint(x: Self.headingLead, y: stripHeight + rowGap) }
        return CGPoint(x: slotLeft(t) + slot / 2 - 2, y: (stripHeight - Self.pillHeight) / 2)
    }
}

extension NotchModel {
    /// Dải cánh bắt đầu ở mép trên màn hình khi có tai thỏ thật, còn không thì ở chỗ cũ của hàng mục.
    var wingStripTop: CGFloat { physicalNotch ? 0 : (hasNotch ? 8 : 10) }
    var wingStripHeight: CGFloat { physicalNotch ? notchHeight : 30 }
    var wingLayout: NotchWingLayout {
        NotchWingLayout(expandedWidth: expandedWidth, notchWidth: notchWidth, physical: physicalNotch, stripHeight: wingStripHeight)
    }
}

// MARK: - Header: hai cánh + hàng nổi bật

/// Header của tai thỏ bung. Hàng 1: các mục nằm ở hai cánh đen hai bên tai thỏ; icon mục đang xem ở yên tại chỗ và sáng lên
/// (vòng kính màu nhấn nảy lên). Hàng 2: chỉ tên mục rơi từ icon đó xuống thành dòng tiêu đề (chữ đậm, không khung, có vạch ngăn),
/// bên phải là phụ kiện của riêng mục đó (mục con, nút, chip…). Tiêu đề cố ý không có nền / viền để không lẫn với chip mục con.
/// Quy ước: một hub không tự vẽ hàng mục con, nó đưa ra một `…HeaderAccessory` để hàng 2 vẽ.
///
/// Tên mọi mục là một lớp riêng vẽ trên cả hai hàng, vị trí tính thẳng từ `NotchWingLayout.titleOrigin`:
/// ngang chạy bằng `layout` (êm), dọc chạy bằng `drop` (nảy nhẹ) nên chuyến bay dài từ cánh phải sang trái
/// không văng ra khỏi mép. Đổi mục theo `m.tab` nên mọi cách chuyển (bấm, phím số, ⌃⇧, thả file) đều có hiệu ứng.
struct NotchHeader: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var perms = PermissionCenter.shared
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var hover: Tab?
    @State private var pressed: Tab?
    /// Chữ tiêu đề mục ở hàng 2 (bản giữ chỗ và bản bay phải cùng font để khớp bề ngang).
    static let titleFont = Font.system(size: 14, weight: .bold, design: .rounded)
    /// Chỉ để chụp ảnh thử bố cục nhãn nổi khi không có chuột thật (mặc định nil).
    nonisolated(unsafe) static var previewHover: Tab?
    nonisolated(unsafe) static var previewReduceMotion = false
    private var reduceMotion: Bool { systemReduceMotion || Self.previewReduceMotion }

    var body: some View {
        let lay = m.wingLayout
        VStack(spacing: lay.rowGap) {
            wingStrip(lay).zIndex(1)
            spotlightRow(lay)
        }
        .frame(width: lay.contentWidth, height: lay.height, alignment: .top)
        .overlay(alignment: .topLeading) { glyphLayer(lay) }
        .overlay(alignment: .topLeading) { titleLayer(lay) }
        .overlay(alignment: .topLeading) { tagLayer(lay) }
        .onAppear { if let h = Self.previewHover { hover = h } }
        .onDisappear {
            hover = nil
            pressed = nil
        }
    }

    // MARK: Hàng 1: hai cánh

    private func wingStrip(_ lay: NotchWingLayout) -> some View {
        let tabs = m.visibleTabs
        let left = NotchWingLayout.leftOrder(tabs)
        let right = NotchWingLayout.rightOrder(tabs)
        return HStack(spacing: 0) {
            // Cánh trái đi từ mép trái vào, như menu app trên thanh menu.
            HStack(spacing: 0) {
                ForEach(left) { slotButton($0, lay) }
            }
            .frame(width: lay.wing, alignment: .leading)
            Color.clear.frame(width: lay.centerGap, height: 1)
            // Cánh phải dồn về mép phải, như icon trạng thái trên thanh menu.
            HStack(spacing: 0) {
                ForEach(right) { slotButton($0, lay) }
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 14)
                    .frame(width: NotchWingLayout.utilityGap)
                utilityButtons(lay)
            }
            .frame(width: lay.wing, alignment: .trailing)
        }
        .frame(height: lay.stripHeight)
        .animation(reduceMotion ? HoverAnim.micro : HoverAnim.layout, value: m.showsMediaTab)
    }

    private func slotButton(_ t: Tab, _ lay: NotchWingLayout) -> some View {
        let selected = m.tab == t
        return Button {
            // Mục đang chọn là ô rỗng chỉ còn vòng mờ: bấm vào không làm gì.
            if !selected { m.tab = t }
        } label: {
            Color.clear
        }
        .buttonStyle(WingSlotStyle(
            tab: t,
            selected: selected,
            hovered: hover == t,
            slot: lay.slot,
            height: lay.stripHeight,
            pressed: $pressed
        ))
        .onHover { inside in
            withAnimation(HoverAnim.chrome) {
                if inside { hover = t } else if hover == t { hover = nil }
            }
        }
        .onDisappear {
            if hover == t { hover = nil }
            if pressed == t { pressed = nil }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
        .accessibilityLabel(t.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func utilityButtons(_ lay: NotchWingLayout) -> some View {
        let hit = CGSize(width: NotchWingLayout.utilityWidth, height: lay.stripHeight)
        return HStack(spacing: 2) {
            // Bánh răng: mở Cài đặt ngay.
            NotchIconButton(
                symbol: "gearshape.fill",
                tint: .white.opacity(0.85),
                name: L("Cài đặt", "Settings"),
                tagAlignment: .bottom,
                size: NotchWingLayout.circle,
                hitSize: hit,
                tagOffsetY: 24
            ) {
                Self.openSettings(for: m.tab)
            }
            // Menu tác vụ app (Mẹo dùng đúng mục đang xem nằm ngay đầu menu).
            NotchIconMenu(
                symbol: "ellipsis",
                tint: .white.opacity(0.85),
                name: L("Tác vụ & Hệ thống", "Actions & App Menu"),
                badgeColor: (m.updateAvailableVersion != nil || !perms.accessibilityTrusted) ? .orange : nil,
                tagAlignment: .bottomTrailing,
                size: NotchWingLayout.circle,
                hitSize: hit,
                tagOffsetY: 24
            ) {
                appMenuItems
            }
        }
    }

    // MARK: Hàng 2: tiêu đề mục + phụ kiện

    private func spotlightRow(_ lay: NotchWingLayout) -> some View {
        HStack(spacing: 8) {
            heading(lay)
            ZStack(alignment: .leading) {
                accessoryHost(m.tab, narrow: lay.expandedWidth < 600)
                    .id(m.tab)
                    .transition(.asymmetric(
                        // Hiện sau khi tên mục gần chạm hàng tiêu đề, để hai thứ không đè lên nhau lúc bay.
                        insertion: .opacity.combined(with: .offset(x: 10)).animation(HoverAnim.layout.delay(reduceMotion ? 0.05 : 0.22)),
                        removal: .opacity.animation(HoverAnim.micro)
                    ))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduceMotion ? HoverAnim.micro : HoverAnim.layout, value: m.tab)
            if let r = m.recording {
                HStack(spacing: 8) {
                    if m.micDenied {
                        NotchMiniIconButton(
                            symbol: "mic.slash.fill",
                            size: 24,
                            iconSize: 10.5,
                            tint: NotchPalette.warning,
                            help: L("Cấp quyền micro để hiện sóng âm", "Allow the microphone to show the sound wave")
                        ) {
                            PermissionCenter.shared.requestMicrophone(collapseNotch: true)
                        }
                    }
                    // Đủ 10 mục + viên thuốc thì không còn chỗ cho tên app lúc bung (dạng gọn vẫn có sóng âm).
                    RecordingBadge(info: r, showName: false)
                }
                .fixedSize()
            }
        }
        .frame(height: lay.height - lay.stripHeight - lay.rowGap)
    }

    /// Tên mục đang xem: chỗ giữ cho chữ (chữ thật nằm ở lớp bay, rơi từ icon xuống) rồi một vạch mảnh ngăn với các nút của mục.
    /// Không nền, không viền: trông như tiêu đề, không như nút, nên không lẫn với chip mục con đang chọn.
    /// Đang quay màn hình thì bỏ tiêu đề để nhường chỗ (icon sáng trên cánh vẫn cho biết đang ở mục nào).
    @ViewBuilder
    private func heading(_ lay: NotchWingLayout) -> some View {
        if m.recording == nil {
            HStack(spacing: 10) {
                Text(m.tab.title)
                    .font(Self.titleFont)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 1, height: 16)
            }
            .padding(.leading, NotchWingLayout.headingLead)
            .frame(height: NotchWingLayout.pillHeight)
            .animation(reduceMotion ? HoverAnim.micro : HoverAnim.layout, value: m.tab)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(m.tab.title)
            .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: Lớp icon + lớp tên bay + nhãn nổi

    /// Icon các mục: luôn nằm ở ô của mình trên cánh.
    private func glyphLayer(_ lay: NotchWingLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(m.visibleTabs) { glyph($0, lay) }
        }
        .animation(reduceMotion ? HoverAnim.micro : HoverAnim.layout, value: m.showsMediaTab)
        .allowsHitTesting(false)
    }

    private func glyph(_ t: Tab, _ lay: NotchWingLayout) -> some View {
        let selected = m.tab == t
        let c = lay.glyphCenter(t)
        let hot = hover == t && !selected
        let box = NotchWingLayout.glyphBox
        return Image(systemName: t.symbol)
            .font(.system(size: NotchWingLayout.glyphSymbol, weight: .semibold))
            .foregroundStyle(selected || hot ? Color.white : Color.white.opacity(0.70))
            .scaleEffect(pressed == t ? 0.94 : (hot ? 1.06 : 1))
            .animation(HoverAnim.micro, value: selected)
            .frame(width: box, height: box)
            .offset(x: c.x - box / 2, y: c.y - box / 2)
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
    }

    /// Tên các mục: tên mục đang xem nằm ở hàng tiêu đề, tên các mục khác nấp (trong suốt, thu nhỏ) tại icon của chúng.
    /// Đổi mục thì tên mới rơi từ icon xuống (ngang `layout`, dọc `drop` nảy nhẹ), tên cũ thu về icon và mờ đi.
    private func titleLayer(_ lay: NotchWingLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(m.visibleTabs) { title($0, lay) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func title(_ t: Tab, _ lay: NotchWingLayout) -> some View {
        let shown = m.tab == t && m.recording == nil
        // Giảm chuyển động: mọi tên đứng yên ở hàng tiêu đề, chỉ mờ đi / hiện lên (cũ và mới đè lên nhau).
        let o = lay.titleOrigin(t, selected: shown || reduceMotion)
        return Text(t.title)
            .font(Self.titleFont)
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .frame(height: NotchWingLayout.pillHeight)
            .scaleEffect(shown || reduceMotion ? 1 : 0.35, anchor: .leading)
            .offset(x: o.x)
            .animation(reduceMotion ? nil : HoverAnim.layout, value: m.tab)
            .opacity(shown ? 1 : 0)
            // Tên mới hiện ra ngay khi rời icon, tên cũ tắt nhanh trên đường về.
            .animation(shown ? HoverAnim.micro.delay(0.03) : HoverAnim.micro, value: m.tab)
            .animation(HoverAnim.micro, value: m.recording != nil)
            .offset(y: o.y)
            .animation(reduceMotion ? nil : HoverAnim.drop, value: m.tab)
    }

    private func tagLayer(_ lay: NotchWingLayout) -> some View {
        ZStack(alignment: .topLeading) {
            // Mục đang xem chỉ hiện nhãn khi tiêu đề bị ẩn (lúc quay màn hình).
            if let h = hover, h != m.tab || m.recording != nil, m.visibleTabs.contains(h) {
                let left = lay.slotLeft(h)
                let align: Alignment = left < 70 ? .bottomLeading : (left + lay.slot > lay.contentWidth - 70 ? .bottomTrailing : .bottom)
                Color.clear
                    .frame(width: lay.slot, height: lay.stripHeight)
                    .overlay(alignment: align) {
                        HoverTag(text: tagText(h))
                            .offset(y: 24)
                            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .top)).combined(with: .offset(y: -4)))
                    }
                    .offset(x: left)
            }
        }
        .allowsHitTesting(false)
    }

    private func tagText(_ t: Tab) -> String {
        guard let a = HotAction(rawValue: t.rawValue), HotkeyCenter.isEnabled(a), let c = HotkeyCenter.combo(a) else {
            return t.title
        }
        return "\(t.title)  \(c.display)"
    }

    // MARK: Phụ kiện từng mục

    /// Khung chứa phụ kiện: luôn đúng phần bề ngang còn lại của hàng (phụ kiện quá rộng không đẩy viên thuốc ra ngoài).
    /// Thân 700 pt đủ chỗ cho mọi mục (phụ kiện tự rút gọn bằng ViewThatFits); thân hẹp 480 pt thì cho cuộn ngang để vẫn bấm tới mọi nút.
    @ViewBuilder
    private func accessoryHost(_ tab: Tab, narrow: Bool) -> some View {
        if narrow {
            ScrollView(.horizontal, showsIndicators: false) {
                accessory(for: tab)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 2)
            }
        } else {
            Color.clear
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) { accessory(for: tab) }
                // Chỉ cắt bề ngang: bóng sáng và độ phóng khi rê chuột của chip vẫn có chỗ ở trên dưới.
                .mask { Rectangle().padding(.vertical, -12) }
        }
    }

    @ViewBuilder
    private func accessory(for tab: Tab) -> some View {
        switch tab {
        case .media: MediaHeaderAccessory(m: m)
        case .shelf: ShelfHeaderAccessory(m: m)
        case .clipboard: ClipboardHeaderAccessory(m: m)
        case .capture: CaptureHeaderAccessory()
        case .notes: NotesHeaderAccessory(m: m)
        case .translate: TranslateHeaderAccessory(m: m)
        case .timer: TimerHeaderAccessory(m: m)
        case .windows: WindowsHeaderAccessory(m: m)
        case .display: DisplayHeaderAccessory()
        case .system: SystemHeaderAccessory()
        case .cleaner: CleanerHeaderAccessory()
        }
    }

    // MARK: Menu ⋯

    @ViewBuilder
    private var appMenuItems: some View {
        Button(L("Mẹo dùng mục này", "Tips for this tab")) {
            let topic = TipTopic(tab: m.tab)
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
            AppDelegate.shared?.showTips(topic)
        }
        Divider()
        if !perms.accessibilityTrusted {
            Button(L("⚠️ Cấp quyền Trợ năng…", "⚠️ Grant Accessibility…")) {
                AppDelegate.shared?.controller.collapse(restoreFocus: false)
                Access.grant(collapseNotch: false)
            }
            Button(L("Đặt lại quyền cũ & cấp lại…", "Reset & Re-grant…")) {
                AppDelegate.shared?.controller.collapse(restoreFocus: false)
                Access.resetAndGrant(collapseNotch: false)
            }
            Button(L("Hiện app trong Finder", "Show App in Finder")) {
                Access.revealAppInFinder()
            }
            Divider()
        }
        if let ver = m.updateAvailableVersion {
            Button(L("⬆︎ Có bản mới Super Notch \(ver)…", "⬆︎ Super Notch \(ver) available…")) {
                AppDelegate.shared?.controller.collapse(restoreFocus: false)
                AppDelegate.shared?.showUpdate()
            }
            Divider()
        }
        Button(L("Mở Bảng lớn…", "Open Big Board…")) {
            AppDelegate.shared?.showLibrary(m.libraryTab)
        }
        Button(L("Dọn dẹp & Gỡ ứng dụng…", "Cleaner & Uninstaller…")) {
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
            CleanerDetailWindow.shared.show()
        }
        Button(L("Biểu đồ Pin 14 ngày…", "14-Day Battery Charts…")) {
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
            BatteryHistoryWindow.shared.show()
        }
        Button(L("Khoá Bộ nhớ tạm riêng tư", "Lock Private Clipboard")) {
            PrivateVault.shared.lock()
        }
        Button(PresentationModeController.shared.isActive
               ? L("Tắt Chế độ Thuyết trình", "Exit Presentation Mode")
               : L("Chế độ Thuyết trình (Ẩn khi chiếu)", "Presentation Mode (Hide for Sharing)")) {
            PresentationModeController.shared.toggle(model: m)
        }
        Button(L("Ẩn tai thỏ", "Hide Super Notch")) {
            AppDelegate.shared?.controller.collapse()
            AppDelegate.shared?.toggleHidden()
        }
        Divider()
        Button(L("Cài đặt…", "Settings…")) {
            Self.openSettings(for: m.tab)
        }
        Button(L("Kiểm tra cập nhật…", "Check for Updates…")) {
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
            AppDelegate.shared?.showUpdate()
        }
        Button(L("Giới thiệu Super Notch", "About Super Notch")) {
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
            AppDelegate.shared?.showAbout()
        }
        Button(L("Báo lỗi…", "Report a Bug…")) {
            AppDelegate.shared?.controller.collapse(restoreFocus: false)
            AppDelegate.shared?.showBug()
        }
        Button(L("Chép nhật ký chẩn đoán", "Copy Diagnostic Log")) {
            AppDelegate.shared?.copyDiag()
        }
        Divider()
        Button(L("Thoát Super Notch", "Quit Super Notch"), role: .destructive) {
            NSApplication.shared.terminate(nil)
        }
    }
}

// MARK: - Ô mục ở cánh

/// Kiểu ô mục: vòng tròn 26 pt trong ô rộng cả `slot` × cao cả dải. Không giữ @State: trạng thái rê chuột do header truyền vào,
/// trạng thái đang nhấn được chuyển qua child view để lớp icon bay cũng lún theo.
private struct WingSlotStyle: ButtonStyle {
    let tab: Tab
    let selected: Bool
    let hovered: Bool
    let slot: CGFloat
    let height: CGFloat
    @Binding var pressed: Tab?

    func makeBody(configuration: Configuration) -> some View {
        WingSlotBody(configuration: configuration, tab: tab, selected: selected, hovered: hovered, slot: slot, height: height, pressed: $pressed)
    }
}

private struct WingSlotBody: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let configuration: ButtonStyleConfiguration
    let tab: Tab
    let selected: Bool
    let hovered: Bool
    let slot: CGFloat
    let height: CGFloat
    @Binding var pressed: Tab?

    var body: some View {
        let down = configuration.isPressed && !selected
        let lit = hovered && !selected
        let fill: Double = selected ? 0 : (down ? NotchTokens.iconPressedFill : (lit ? NotchTokens.iconHoverFill : NotchTokens.iconIdleFill))
        let ring: Double = selected ? 0 : (lit ? NotchTokens.iconHoverStroke : 0)
        return ZStack {
            Circle().fill(Color.white.opacity(fill))
            Circle().strokeBorder(Color.white.opacity(ring), lineWidth: 1)
            // Mục đang xem: icon ở yên tại chỗ, vòng kính màu nhấn nảy lên sau nó và toả sáng nhẹ.
            Circle()
                .fill(NotchPalette.accent.opacity(0.30))
                .overlay(Circle().strokeBorder(NotchPalette.accent.opacity(0.70), lineWidth: 1))
                .shadow(color: NotchPalette.accent.opacity(selected ? 0.55 : 0), radius: 7)
                .scaleEffect(selected ? 1 : 0.5)
                .opacity(selected ? 1 : 0)
                .animation(reduceMotion ? HoverAnim.micro : HoverAnim.drop, value: selected)
        }
        .frame(width: NotchWingLayout.circle, height: NotchWingLayout.circle)
        .shadow(color: .white.opacity(lit ? 0.12 : 0), radius: lit ? 6 : 0)
        .scaleEffect(down ? NotchTokens.iconPressedScale : (lit ? NotchTokens.iconHoverScale : 1))
        .animation(HoverAnim.interactive, value: selected)
        .frame(width: slot, height: height)
        .contentShape(Rectangle())
        .onChange(of: configuration.isPressed) { _, isDown in
            if isDown && !selected { pressed = tab } else if pressed == tab { pressed = nil }
        }
        .onDisappear { if pressed == tab { pressed = nil } }
    }
}

extension NotchHeader {
    /// Bánh răng / "Cài đặt…" mở thẳng trang Cài đặt của mục đang xem và cuộn tới thẻ liên quan.
    @MainActor static func openSettings(for tab: Tab) {
        let card = tab.settingsCard
        AppDelegate.shared?.controller.collapse(restoreFocus: false)
        AppDelegate.shared?.showSettings(section: card.page)
        SettingsRouter.shared.open(card)
    }
}

extension Tab {
    /// Thẻ Cài đặt gần nhất với mục này trên tai thỏ.
    var settingsCard: SettingsCard {
        switch self {
        case .media: return .music
        case .shelf, .clipboard: return .clipboard
        case .capture: return .screenshots
        case .notes: return .calendar
        case .translate: return .translate
        case .timer: return .focus
        case .windows: return .shortcutsWindows
        case .display: return .displays
        case .system: return .chargeLimit
        case .cleaner: return .cleaner
        }
    }
}
