import AppKit
import SwiftUI

// Chọn nhiều thẻ Bộ nhớ tạm: kéo khung ở chỗ trống, ⌘ bấm (thêm/bớt), ⇧ bấm (chọn dải), ⌘A (chọn hết).
// Chọn xong thì làm một lần cho cả nhóm: chép gộp, Copy liên tục, ghim, cất Riêng tư, xoá.

/// Vị trí từng thẻ Bộ nhớ tạm trong vùng kéo khung.
struct ClipFrameKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] { [:] }
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

@MainActor
final class SelectionMarqueeState<ID: Hashable>: ObservableObject {
    @Published var rect: CGRect?
    var base: Set<ID> = []
    var visibleIDs: Set<ID> = []
    var frames: [ID: CGRect] = [:]
}

typealias ClipMarqueeState = SelectionMarqueeState<UUID>

/// Bộ xử lý kéo khung chọn nhiều thẻ / file dùng chung, cache `visibleIDs` ngay lúc bắt đầu kéo.
struct MarqueeSelectModifier<ID: Hashable, FrameKey: PreferenceKey>: ViewModifier where FrameKey.Value == [ID: CGRect] {
    let space: String
    @ObservedObject var state: SelectionMarqueeState<ID>
    var root = true
    var outset = EdgeInsets()
    @Binding var selection: Set<ID>
    @Binding var marqueeActive: Bool
    let canBegin: () -> Bool
    let snapshotVisibleIDs: () -> Set<ID>

    func body(content: Content) -> some View {
        let caught = content.background(
            Color.white.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(drag)
                .padding(EdgeInsets(top: -outset.top, leading: -outset.leading,
                                    bottom: -outset.bottom, trailing: -outset.trailing))
        )
        if root {
            caught
                .overlay(alignment: .topLeading) {
                    if let r = state.rect, r.width > 2 || r.height > 2 {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.accentColor.opacity(0.18))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1))
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: space)
                .onPreferenceChange(FrameKey.self) { f in state.frames = f }
        } else {
            caught
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
            .onChanged { v in
                guard canBegin() else { return }
                if state.rect == nil {
                    let mods = NSEvent.modifierFlags
                    state.base = mods.contains(.command) || mods.contains(.shift) ? selection : []
                    state.visibleIDs = snapshotVisibleIDs()
                    marqueeActive = true
                }
                let r = CGRect(
                    x: min(v.startLocation.x, v.location.x),
                    y: min(v.startLocation.y, v.location.y),
                    width: abs(v.location.x - v.startLocation.x),
                    height: abs(v.location.y - v.startLocation.y)
                )
                state.rect = r
                var sel = state.base
                if r.width > 2 || r.height > 2 {
                    for (id, f) in state.frames where f.intersects(r) && state.visibleIDs.contains(id) {
                        sel.insert(id)
                    }
                }
                if sel != selection { selection = sel }
            }
            .onEnded { _ in
                state.rect = nil
                marqueeActive = false
            }
    }
}

/// Giống khung chọn của Kệ file: kéo ở chỗ trống để chọn, giữ ⌘/⇧ thì cộng thêm, bấm chỗ trống (không kéo) thì bỏ chọn.
/// `root` = vùng ngoài cùng: đặt hệ toạ độ, vẽ khung, gom vị trí thẻ.
struct ClipMarquee: ViewModifier {
    @ObservedObject var m: NotchModel
    let space: String
    @ObservedObject var state: ClipMarqueeState
    var root = true
    var outset = EdgeInsets()

    func body(content: Content) -> some View {
        content.modifier(
            MarqueeSelectModifier<UUID, ClipFrameKey>(
                space: space,
                state: state,
                root: root,
                outset: outset,
                selection: $m.clipMulti,
                marqueeActive: $m.marqueeActive,
                canBegin: { !(m.clipFilter == .vault && !m.privateUnlocked) },
                snapshotVisibleIDs: { Set(m.visibleClips.map(\.id)) }
            )
        )
    }
}

@MainActor
enum ClipSelect {
    /// Thẻ đang chọn và còn hiện trên màn hình, theo thứ tự đang hiện (mới trước).
    static func items(_ m: NotchModel) -> [ClipItem] {
        m.visibleClips.filter { m.clipMulti.contains($0.id) }
    }

    /// ⌘ bấm: thêm/bớt một thẻ. ⇧ bấm: chọn cả dải từ thẻ bấm trước tới thẻ này.
    static func click(_ item: ClipItem, m: NotchModel, range: Bool) {
        let list = m.visibleClips
        if range, let a = m.clipAnchor, let ia = list.firstIndex(where: { $0.id == a }),
           let ib = list.firstIndex(where: { $0.id == item.id }) {
            m.clipMulti.formUnion(list[min(ia, ib)...max(ia, ib)].map(\.id))
            return
        }
        if m.clipMulti.contains(item.id) { m.clipMulti.remove(item.id) } else { m.clipMulti.insert(item.id) }
        m.clipAnchor = item.id
    }

    static func clear(_ m: NotchModel) {
        m.clipMulti = []
        m.clipAnchor = nil
    }

    static func selectAll(_ m: NotchModel) {
        m.clipMulti = Set(m.visibleClips.map(\.id))
    }

    /// Chép gộp: toàn file thì chép cả nhóm file (dán vào Finder được hết); có chữ thì nối chữ mỗi mục một dòng
    /// (file thì thành đường dẫn). Ảnh không nối vào chữ được nên bỏ qua. Trả về số mục đã chép.
    @discardableResult
    static func copyJoined(_ m: NotchModel) -> Int {
        let its = items(m)
        guard !its.isEmpty else { return 0 }
        let vault = m.clipFilter == .vault
        var urls: [URL] = []
        var texts: [String] = []
        var used = 0
        for it in its.reversed() { // cũ trước, đúng thứ tự đã copy
            switch it.kind {
            case .files(let u): urls += u; texts += u.map(\.path); used += 1
            case .text(let s): texts.append(s); used += 1
            case .image: break
            }
        }
        let onlyFiles = !urls.isEmpty && its.allSatisfy { if case .files = $0.kind { return true } else { return false } }
        if onlyFiles {
            if vault {
                PrivateVault.shared.copyRaw(ClipItem(kind: .files(urls)))
            } else {
                // Ghi như copy thường để nhóm file mới hiện đầu lịch sử.
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects(urls as [NSURL])
            }
        } else if !texts.isEmpty {
            let joined = texts.joined(separator: "\n")
            if vault {
                PrivateVault.shared.copyRaw(ClipItem(kind: .text(joined)))
            } else {
                ClipboardWatcher.shared?.copyText(joined, source: L("Super Notch · gộp \(used) mục", "Super Notch · merged \(used) items"))
            }
        } else if let img = its.first(where: { if case .image = $0.kind { return true } else { return false } }) {
            // Toàn ảnh: chỉ chép được một ảnh mỗi lần, lấy ảnh mới nhất (muốn dán hết thì dùng Copy liên tục).
            if vault { PrivateVault.shared.copy(img) } else { ClipboardWatcher.shared?.restore(img) }
            return 1
        }
        return used
    }

    /// Nạp các mục đã chọn vào Copy liên tục, dán theo thứ tự đã copy (cũ trước).
    static func pasteInOrder(_ m: NotchModel) {
        let its = items(m).sorted { $0.date < $1.date }
        guard !its.isEmpty else { return }
        clear(m)
        PasteStack.shared.start(with: its)
    }

    /// Ghim cả nhóm; nếu đã ghim hết rồi thì bỏ ghim cả nhóm.
    static func togglePin(_ m: NotchModel) {
        guard let w = ClipboardWatcher.shared else { return }
        let its = items(m)
        let allPinned = its.allSatisfy { w.isPinned($0) }
        for it in its.reversed() where w.isPinned(it) == allPinned { w.togglePin(it) }
        clear(m)
    }

    static func toPrivate(_ m: NotchModel) {
        let its = items(m)
        clear(m)
        for it in its.reversed() { PrivateVault.shared.add(it) }
    }

    static func moveOut(_ m: NotchModel) {
        let all = items(m)
        // Lịch sử chỉ giữ Prefs.clipLimit mục: đưa ra nhiều hơn thì mục đưa ra trước bị đẩy rơi mất.
        let its = all.prefix(Prefs.clipLimit)
        clear(m)
        for it in its.reversed() { PrivateVault.shared.moveOut(it) }
        let kept = all.count - its.count
        if kept > 0 {
            PrivateVault.shared.setStatus(L("Còn \(kept) mục ở lại Riêng tư (lịch sử giữ tối đa \(Prefs.clipLimit) mục)",
                                            "\(kept) items stayed in Private (history holds up to \(Prefs.clipLimit))"))
        }
    }

    static func delete(_ m: NotchModel) {
        let its = items(m)
        clear(m)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            for it in its {
                if m.clipFilter == .vault { PrivateVault.shared.delete(it) } else { ClipboardWatcher.shared?.remove(it) }
            }
        }
    }

    static func allPinned(_ m: NotchModel) -> Bool {
        guard let w = ClipboardWatcher.shared else { return false }
        let its = items(m)
        return !its.isEmpty && its.allSatisfy { w.isPinned($0) }
    }
}

/// Hàng nút thay cho hàng lọc khi đang chọn nhiều thẻ.
struct ClipSelectionBar: View {
    @ObservedObject var m: NotchModel
    var large = false
    @State private var copied = 0
    @State private var clearWork: DispatchWorkItem?

    var body: some View {
        let n = ClipSelect.items(m).count
        let vault = m.clipFilter == .vault
        HStack(spacing: large ? 8 : 5) {
            Text(copied > 0 ? L("Đã chép gộp \(copied) mục", "Copied \(copied) items as one") : L("Đã chọn \(n)", "\(n) selected"))
                .font(.system(size: large ? 13 : 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(copied > 0 ? Color.green : Color.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 4)
            act("doc.on.doc", L("Chép gộp", "Copy merged"), help: L("Chép tất cả thành một lần dán (chữ nối mỗi mục một dòng, file chép cả nhóm)", "Copy everything as one paste (text joined one item per line, files copied together)")) {
                let c = ClipSelect.copyJoined(m)
                guard c > 0 else { return }
                copied = c
                clearWork?.cancel()
                let w = DispatchWorkItem {
                    MainActor.assumeIsolated {
                        copied = 0
                        ClipSelect.clear(m)
                    }
                }
                clearWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: w)
            }
            if !vault {
                act("square.stack.3d.up.fill", L("Copy liên tục", "Paste Stack"), tint: .orange,
                    help: L("⌘V dán lần lượt từng mục đã chọn, theo thứ tự đã copy (cũ trước)", "⌘V pastes the selected items one by one, in the order they were copied (oldest first)")) { ClipSelect.pasteInOrder(m) }
                let pinned = ClipSelect.allPinned(m)
                act(pinned ? "pin.slash" : "pin.fill", pinned ? L("Bỏ ghim", "Unpin") : L("Ghim", "Pin"),
                    help: pinned ? L("Bỏ ghim cả nhóm", "Unpin all") : L("Ghim cả nhóm", "Pin all")) { ClipSelect.togglePin(m) }
                act("lock.fill", L("Riêng tư", "Private"), help: L("Cất cả nhóm vào Riêng tư (khoá bằng vân tay)", "Move all to Private (locked with Touch ID)")) { ClipSelect.toPrivate(m) }
            } else {
                act("lock.open", L("Bỏ khỏi Riêng tư", "Remove from Private"), help: L("Đưa cả nhóm về Bộ nhớ tạm thường", "Move all back to the regular clipboard")) { ClipSelect.moveOut(m) }
            }
            act("trash", L("Xoá", "Delete"), tint: .red, help: vault ? L("Xoá hẳn cả nhóm khỏi Riêng tư", "Permanently delete all from Private") : L("Xoá cả nhóm khỏi lịch sử", "Delete all from history")) {
                ClipSelect.delete(m)
            }
            Spacer(minLength: 4)
            if large && n < m.visibleClips.count {
                act(nil, L("Chọn hết", "Select all"), help: "⌘A") { ClipSelect.selectAll(m) }
            }
            NotchMiniIconButton(
                symbol: "xmark",
                size: large ? 28 : 24,
                iconSize: large ? 12 : 10.5,
                fillOpacity: 0.12,
                help: L("Bỏ chọn (Esc)", "Deselect (Esc)")
            ) {
                ClipSelect.clear(m)
            }
        }
        .padding(.vertical, 2)
    }

    private func act(_ symbol: String?, _ title: String, tint: Color? = nil, help: String,
                     _ run: @escaping () -> Void) -> some View {
        let tier: NotchButtonTier = tint == .red ? .destructive : (tint != nil ? .tinted : .secondary)
        return Button(action: run) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: large ? 11 : 9.5, weight: .bold)) }
                Text(title)
            }
        }
        .buttonStyle(NotchButtonStyle(tier, tint: tint, size: large ? .regular : .compact))
        .help(help)
    }
}

/// Menu chuột phải khi bấm vào một thẻ nằm trong nhóm đang chọn: làm cho cả nhóm.
struct ClipSelectionMenu: View {
    @ObservedObject var m: NotchModel

    var body: some View {
        let n = ClipSelect.items(m).count
        let vault = m.clipFilter == .vault
        Button(L("Chép gộp \(n) mục", "Copy \(n) items merged")) {
            if ClipSelect.copyJoined(m) > 0 { ClipSelect.clear(m) }
        }
        if !vault {
            Button(L("Copy liên tục \(n) mục (⌘V dán lần lượt)", "Paste Stack with \(n) items (⌘V pastes one by one)")) { ClipSelect.pasteInOrder(m) }
            Button(ClipSelect.allPinned(m) ? L("Bỏ ghim \(n) mục", "Unpin \(n) items") : L("Ghim \(n) mục", "Pin \(n) items")) { ClipSelect.togglePin(m) }
            Button(L("Chuyển \(n) mục vào Riêng tư 🔒", "Move \(n) items to Private 🔒")) { ClipSelect.toPrivate(m) }
        } else {
            Button(L("Bỏ \(n) mục khỏi Riêng tư", "Remove \(n) items from Private")) { ClipSelect.moveOut(m) }
        }
        Divider()
        Button(L("Bỏ chọn", "Deselect")) { ClipSelect.clear(m) }
        Button(vault ? L("Xoá hẳn \(n) mục", "Permanently delete \(n) items") : L("Xoá \(n) mục", "Delete \(n) items")) { ClipSelect.delete(m) }
    }
}
