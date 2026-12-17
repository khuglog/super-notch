// Super Notch — Bảng nổi Bộ nhớ tạm (Floating Clipboard Panel, ⌘⇧C) hiện cạnh con trỏ chuột.

import AppKit
import Carbon.HIToolbox
import SwiftUI

private final class FloatingClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingClipboardPanelController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = FloatingClipboardPanelController()

    @Published var isOpen: Bool = false
    @Published var isPinnedOpen: Bool = false
    @Published var searchQuery: String = "" {
        didSet { selectedIndex = 0 }
    }
    /// `nil` = Gần đây (tất cả lịch sử); ngược lại là `ClipBoard.id` trong mục Ghim.
    @Published var selectedBoardID: String? = nil {
        didSet { selectedIndex = 0 }
    }
    @Published var selectedIndex: Int = 0

    private var panel: FloatingClipPanel?
    private weak var model: NotchModel?
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?

    private static let panelSize = CGSize(width: 400, height: 476)

    private override init() {
        super.init()
    }

    func toggle(model: NotchModel) {
        if isOpen && panel?.isVisible == true {
            close()
        } else {
            show(model: model)
        }
    }

    func show(model: NotchModel) {
        // Khối Bộ nhớ tạm tắt thì không mở bảng nổi (từ bất kỳ lối vào nào).
        guard FeatureCenter.shared.isEnabled(.clipboard) else { return }
        self.model = model
        AppDelegate.shared?.controller.collapse(restoreFocus: false)

        if panel == nil {
            let p = FloatingClipPanel(
                contentRect: CGRect(origin: .zero, size: Self.panelSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.delegate = self
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating
            p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.appearance = NSAppearance(named: .darkAqua)
            p.sharingType = Prefs.hideFloatingFromScreenSharing ? .none : .readOnly

            let host = FirstClickHostingView(rootView: FloatingClipboardRootView(m: model, ctrl: self))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            p.contentView = host
            panel = p
        } else if let p = panel, p.contentView == nil {
            let host = FirstClickHostingView(rootView: FloatingClipboardRootView(m: model, ctrl: self))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            p.contentView = host
        }

        selectedIndex = 0
        positionNearCursor()
        panel?.level = .floating
        panel?.sharingType = Prefs.hideFloatingFromScreenSharing ? .none : .readOnly
        panel?.orderFrontRegardless()
        panel?.makeKey()
        isOpen = true
        installMonitors()
    }

    func close() {
        removeMonitors()
        isOpen = false
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    func lowerLevel() {
        panel?.level = .normal
    }

    func syncSharingType() {
        panel?.sharingType = Prefs.hideFloatingFromScreenSharing ? .none : .readOnly
    }

    func stop() {
        close()
        panel?.close()
        panel = nil
    }

    func currentItems() -> [ClipItem] {
        guard let m = model else { return [] }
        let base: [ClipItem]
        if let bid = selectedBoardID {
            base = m.pins.filter { ($0.boardID ?? ClipBoard.defaultID) == bid }
        } else {
            base = m.clips
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { $0.matches(q) }
    }

    func activateItem(_ item: ClipItem, directPaste: Bool) {
        let shouldDirectPaste = directPaste && Prefs.clipboardDirectPaste
        guard shouldDirectPaste else {
            if !isPinnedOpen { close() }
            ClipboardWatcher.shared?.restore(item)
            return
        }
        guard isPinnedOpen else {
            close()
            DirectPasteController.shared.activateAndPaste(item, fromActivatingWindow: false, collapseNotch: false)
            return
        }
        // Đang ghim: bảng đang giữ phím, ⌘V sẽ rơi vào chính bảng. Ẩn bảng đi, dán vào app đích, rồi hiện lại mà không giành phím.
        panel?.orderOut(nil)
        DirectPasteController.shared.activateAndPaste(item, fromActivatingWindow: true, collapseNotch: false) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                MainActor.assumeIsolated {
                    guard let self, self.isOpen, self.isPinnedOpen, let p = self.panel else { return }
                    p.orderFrontRegardless()
                }
            }
        }
    }

    func cycleBoard() {
        let boardIDs: [String?] = [nil] + ClipBoardManager.shared.boards.map { Optional($0.id) }
        if let curIdx = boardIDs.firstIndex(of: selectedBoardID) {
            selectedBoardID = boardIDs[(curIdx + 1) % boardIDs.count]
        } else {
            selectedBoardID = nil
        }
    }

    private func positionNearCursor() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let vis = (screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)).insetBy(dx: 12, dy: 12)
        let sz = Self.panelSize
        var x = mouse.x + 14
        if x + sz.width > vis.maxX {
            x = mouse.x - sz.width - 14
        }
        x = min(max(x, vis.minX), max(vis.minX, vis.maxX - sz.width))
        var y = mouse.y - sz.height + 36
        y = min(max(y, vis.minY), max(vis.minY, vis.maxY - sz.height))
        panel.setFrame(CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: sz), display: true)
    }

    private func installMonitors() {
        removeMonitors()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, self.isOpen, event.window === self.panel else { return false }
                return self.handleKeyDown(event)
            }
            return handled ? nil : event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, !self.isPinnedOpen, let p = self.panel else { return }
                if !p.frame.contains(NSEvent.mouseLocation) {
                    self.close()
                }
            }
        }
    }

    private func removeMonitors() {
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
    }

    private func handleKeyDown(_ e: NSEvent) -> Bool {
        let items = currentItems()
        switch Int(e.keyCode) {
        case kVK_Escape:
            if !searchQuery.isEmpty {
                searchQuery = ""
            } else {
                close()
            }
            return true
        case kVK_DownArrow:
            guard !items.isEmpty else { return true }
            selectedIndex = (selectedIndex + 1) % items.count
            return true
        case kVK_UpArrow:
            guard !items.isEmpty else { return true }
            selectedIndex = (selectedIndex - 1 + items.count) % items.count
            return true
        case kVK_Tab:
            cycleBoard()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard !items.isEmpty else { return true }
            let idx = min(max(0, selectedIndex), items.count - 1)
            let shift = e.modifierFlags.contains(.shift)
            activateItem(items[idx], directPaste: !shift)
            return true
        default:
            return false
        }
    }
}

// MARK: - Giao diện Bảng nổi Clipboard

private struct FloatingClipboardRootView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject var ctrl: FloatingClipboardPanelController
    @ObservedObject private var boardMgr = ClipBoardManager.shared
    @FocusState private var searchFocused: Bool

    var body: some View {
        let items = ctrl.currentItems()
        VStack(spacing: 8) {
            headerBar(count: items.count)
            searchBar
            boardStrip
            itemList(items)
            footerLegend
        }
        .padding(12)
        .frame(width: 400, height: 476)
        .background(GlassBackdrop(radius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                searchFocused = true
            }
        }
    }

    private func headerBar(count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.on.clipboard.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NotchPalette.accent)
            Text(L("Bộ nhớ tạm", "Clipboard"))
                .font(.system(size: 13, weight: .semibold))
            Text("\(count)")
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                NotchMiniIconButton(
                    symbol: ctrl.isPinnedOpen ? "pin.fill" : "pin",
                    size: 24,
                    iconSize: 10.5,
                    foreground: ctrl.isPinnedOpen ? NotchPalette.warning : .white.opacity(0.8),
                    tint: ctrl.isPinnedOpen ? NotchPalette.warning : nil,
                    help: L("Ghim bảng nổi luôn mở", "Keep panel pinned open")
                ) {
                    ctrl.isPinnedOpen.toggle()
                }
                NotchMiniIconButton(
                    symbol: "arrow.up.left.and.arrow.down.right",
                    size: 24,
                    iconSize: 10.5,
                    help: L("Mở bảng lớn", "Open Big Board")
                ) {
                    ctrl.close()
                    AppDelegate.shared?.showLibrary(.clipboard)
                }
                NotchMiniIconButton(
                    symbol: "xmark",
                    size: 24,
                    iconSize: 10.5,
                    help: L("Đóng (Esc)", "Close (Esc)")
                ) {
                    ctrl.close()
                }
            }
            .layoutPriority(1)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.45))
            TextField(L("Tìm nhanh… (@image, @link, @tên-app)", "Search… (@image, @link, @app)"), text: $ctrl.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($searchFocused)
            if !ctrl.searchQuery.isEmpty {
                NotchMiniIconButton(symbol: "xmark", size: 18, iconSize: 8.5, help: L("Xoá tìm kiếm", "Clear search")) {
                    ctrl.searchQuery = ""
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.white.opacity(0.09)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
    }

    private var boardStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(HoverAnim.layout) { ctrl.selectedBoardID = nil }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock").font(.system(size: 9.5, weight: .semibold))
                        Text(L("Gần đây", "Recent"))
                        Text("\(m.clips.count)").monospacedDigit().opacity(0.6)
                    }
                }
                .buttonStyle(NotchChipStyle(selected: ctrl.selectedBoardID == nil, size: .micro))

                ForEach(boardMgr.boards) { board in
                    let count = m.pins.filter { ($0.boardID ?? ClipBoard.defaultID) == board.id }.count
                    Button {
                        withAnimation(HoverAnim.layout) { ctrl.selectedBoardID = board.id }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: board.symbol).font(.system(size: 9.5, weight: .semibold))
                            Text(board.name)
                            Text("\(count)").monospacedDigit().opacity(0.6)
                        }
                    }
                    .buttonStyle(NotchChipStyle(selected: ctrl.selectedBoardID == board.id, size: .micro))
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func itemList(_ items: [ClipItem]) -> some View {
        Group {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.28))
                    Text(ctrl.searchQuery.isEmpty ? L("Chưa có mục nào", "No items yet") : L("Không tìm thấy mục nào khớp", "No matching items"))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                FloatingClipRow(
                                    item: item,
                                    selected: idx == ctrl.selectedIndex,
                                    pinned: ClipboardWatcher.shared?.isPinned(item) ?? false
                                ) {
                                    ctrl.selectedIndex = idx
                                    ctrl.activateItem(item, directPaste: true)
                                } onCopyOnly: {
                                    ctrl.activateItem(item, directPaste: false)
                                } onPin: {
                                    ClipboardWatcher.shared?.togglePin(item)
                                } onDelete: {
                                    ClipboardWatcher.shared?.remove(item)
                                }
                                .id(idx)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onChange(of: ctrl.selectedIndex) { _, newIdx in
                        withAnimation(HoverAnim.micro) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerLegend: some View {
        HStack(spacing: 10) {
            Text(L("↑↓ Chọn", "↑↓ Move"))
            Text(Prefs.clipboardDirectPaste ? L("↩ Dán ngay", "↩ Paste") : L("↩ Chép", "↩ Copy"))
            Text(L("⇧↩ Chỉ chép", "⇧↩ Copy only"))
            Text(L("⇥ Đổi bảng", "⇥ Board"))
            Spacer(minLength: 0)
            Text(L("Esc Đóng", "Esc Close"))
        }
        .font(.system(size: 10))
        .foregroundStyle(.white.opacity(0.42))
    }
}

private struct FloatingClipRow: View {
    let item: ClipItem
    let selected: Bool
    let pinned: Bool
    let onActivate: () -> Void
    let onCopyOnly: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void

    @State private var hovered = false

    var body: some View {
        let showActions = hovered || selected
        ZStack(alignment: .trailing) {
            Button(action: onActivate) {
                HStack(spacing: 9) {
                    leadingPreview
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name ?? item.linkTitle ?? item.preview)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        HStack(spacing: 5) {
                            if let app = item.sourceName, !app.isEmpty {
                                Text(app).lineLimit(1)
                            }
                            Text("· \(ClipCard.ago(item.date))")
                                .monospacedDigit()
                            if let ocr = item.ocrText, !ocr.isEmpty {
                                Text("OCR")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(NotchPalette.accent.opacity(0.28)))
                                    .foregroundStyle(.white)
                            }
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                    }
                    Spacer(minLength: showActions ? 70 : 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(NotchRowButtonStyle(selected: selected, cornerRadius: 10))

            if showActions {
                HStack(spacing: 4) {
                    NotchMiniIconButton(symbol: "doc.on.doc", size: 22, iconSize: 9.5, help: L("Chỉ sao chép", "Copy only"), action: onCopyOnly)
                    NotchMiniIconButton(
                        symbol: pinned ? "pin.fill" : "pin",
                        size: 22,
                        iconSize: 9.5,
                        foreground: pinned ? NotchPalette.warning : .white,
                        tint: pinned ? NotchPalette.warning : nil,
                        help: pinned ? L("Bỏ ghim", "Unpin") : L("Ghim", "Pin"),
                        action: onPin
                    )
                    NotchMiniIconButton(
                        symbol: "trash",
                        size: 22,
                        iconSize: 9.5,
                        foreground: NotchPalette.destructiveSoftText,
                        tint: NotchPalette.destructive,
                        help: L("Xoá", "Delete"),
                        action: onDelete
                    )
                }
                .padding(.trailing, 7)
                .transition(.opacity)
            }
        }
        .onHover { inside in
            withAnimation(HoverAnim.micro) { hovered = inside }
        }
        .onDisappear { hovered = false }
    }

    @ViewBuilder
    private var leadingPreview: some View {
        if case .image(let ci) = item.kind {
            Image(nsImage: ci.thumb)
                .resizable()
                .scaledToFill()
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else if item.category == .color, let t = item.text, let color = ClipParse.color(t) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: color))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                .frame(width: 34, height: 34)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 34, height: 34)
                Image(systemName: item.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}
