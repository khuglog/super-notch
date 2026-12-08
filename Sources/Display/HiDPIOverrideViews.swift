// Super Notch — Giao diện thêm độ phân giải HiDPI bằng tệp ghi đè: trình sửa trên tai thỏ (Màn hình → Phân giải & Hz),
// dấu "+" trong danh sách độ phân giải, và mục quản lý trong cửa sổ Cài đặt.

import AppKit
import CoreGraphics
import SwiftUI

// MARK: - Trình sửa trên tai thỏ

/// Phủ đúng khung hai thẻ của sub-tab "Phân giải & Hz" (không làm tai thỏ cao thêm): phần chip co giãn theo chỗ còn lại.
struct HiDPIOverrideEditor: View {
    let displayID: CGDirectDisplayID

    @ObservedObject private var dm = DisplayManager.shared
    @ObservedObject private var hm = HiDPIOverrideManager.shared

    @State private var result: HiDPIAnalysisResult?
    @State private var selection: Set<HiDPISize> = []
    @State private var customSizes: [HiDPISize] = []
    @State private var customW = ""
    @State private var customH = ""
    @State private var note: EditorNote?
    @State private var lastName = ""
    /// false: chế độ gọn (một nút Mở khoá). true: tự chọn từng cỡ.
    @State private var advanced = false

    private struct EditorNote: Equatable {
        let text: String
        let isError: Bool
    }

    private var display: ManagedDisplay? {
        dm.displays.first(where: { $0.id == displayID })
    }

    /// Đổi khi màn hình, kết quả cài/gỡ hoặc danh sách chế độ đổi → tính lại đề xuất.
    private var refreshToken: String {
        let hidpiCount = display?.modes.filter(\.isHiDPI).count ?? -1
        return "\(displayID)-\(hm.revision)-\(hidpiCount)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            switch result {
            case .ready(let a):
                if advanced {
                    chipArea(a)
                    statusLine(a)
                    footer(a)
                } else {
                    simpleContent(a)
                }
            case .blocked(let reason):
                blockedContent(reason)
            case nil:
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .onAppear { refresh() }
        .onChange(of: refreshToken) { refresh() }
        .onChange(of: displayID) {
            advanced = false
            customSizes = []
            customW = ""
            customH = ""
            note = nil
        }
    }

    // MARK: Phần đầu

    private var header: some View {
        HStack(spacing: 6) {
            if advanced {
                NotchMiniIconButton(symbol: "chevron.left", size: 22, iconSize: 9.5, help: L("Quay lại", "Back")) {
                    withAnimation(HoverAnim.layout) { advanced = false }
                    note = nil
                }
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
            }
            Text(advanced ? L("Tự chọn cỡ HiDPI", "Choose HiDPI sizes") : L("Mở khoá HiDPI", "Unlock HiDPI"))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
            Text(display?.name ?? lastName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(NotchPalette.textSecondary)
                .lineLimit(1)
            if advanced, case .ready(let a) = result {
                Text(L("gốc \(a.nativeWidth)×\(a.nativeHeight) · \(a.aspectLabel)", "native \(a.nativeWidth)×\(a.nativeHeight) · \(a.aspectLabel)"))
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 4)
            if advanced, case .ready(let a) = result {
                legend(a)
            }
            NotchMiniIconButton(symbol: "xmark", size: 22, iconSize: 9.5, help: L("Đóng", "Close")) {
                close()
            }
        }
    }

    @ViewBuilder
    private func legend(_ a: HiDPIDisplayAnalysis) -> some View {
        let showAvailable = a.candidates.contains { $0.alreadyAvailable && !$0.installed }
        let showWarning = a.candidates.contains(where: \.mayNotBeSupported) || customSizes.contains { a.candidate(for: $0).mayNotBeSupported }
        HStack(spacing: 8) {
            if showAvailable {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold))
                    Text(L("macOS có sẵn", "built in"))
                }
            }
            if showWarning {
                HStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(NotchPalette.warning)
                    Text(L("có thể không chạy", "may not work"))
                }
            }
        }
        .font(.system(size: 9.5, weight: .medium))
        .foregroundStyle(NotchPalette.textMuted)
        .lineLimit(1)
        .fixedSize()
    }

    // MARK: Chế độ gọn

    private enum SimpleState {
        case unlock([HiDPISize])
        case nothingMissing
        case stale([HiDPISize])
        case notLoaded([HiDPISize])
        case unlocked([HiDPISize])
    }

    private func simpleState(_ a: HiDPIDisplayAnalysis) -> SimpleState {
        let ours = a.installedSizes.sorted()
        if ours.isEmpty {
            let toAdd = a.unlockSelection.sorted()
            return toAdd.isEmpty ? .nothingMissing : .unlock(toAdd)
        }
        if hm.installed[a.key]?.formatIsStale ?? false { return .stale(ours) }
        if a.installedButNotLoaded { return .notLoaded(ours) }
        return .unlocked(ours)
    }

    private func simpleContent(_ a: HiDPIDisplayAnalysis) -> some View {
        let state = simpleState(a)
        return VStack(alignment: .leading, spacing: 6) {
            simpleTitle(state)
            sizeTags(state)
            Spacer(minLength: 0)
            simpleStatus(a, state: state)
            simpleFooter(a, state: state)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func simpleTitle(_ state: SimpleState) -> some View {
        let (icon, color, text): (String?, Color, String) = {
            switch state {
            case .unlock(let s):
                return (nil, NotchPalette.textPrimary,
                        L("Thêm \(s.count) độ phân giải HiDPI mà macOS chưa cho chọn:",
                          "Add \(s.count) HiDPI resolutions macOS doesn't offer:"))
            case .nothingMissing:
                return ("checkmark.circle.fill", NotchPalette.textSecondary,
                        L("macOS đã có đủ các độ phân giải HiDPI phổ biến cho màn này.",
                          "macOS already offers the common HiDPI resolutions for this display."))
            case .stale(let s):
                return ("exclamationmark.triangle.fill", NotchPalette.warning,
                        L("\(s.count) độ phân giải đã thêm bằng bản cũ bị macOS bỏ qua (sai định dạng). Bấm Sửa lại.",
                          "\(s.count) resolutions added by an older version are ignored by macOS (wrong format). Click Fix."))
            case .notLoaded(let s):
                return ("clock.fill", NotchPalette.warning,
                        L("Đã ghi \(s.count) độ phân giải nhưng macOS chưa nạp.",
                          "\(s.count) resolutions are written but macOS hasn't loaded them yet."))
            case .unlocked(let s):
                return ("checkmark.circle.fill", NotchPalette.positive,
                        L("Đã mở khoá \(s.count) độ phân giải HiDPI. Chọn trong danh sách Độ phân giải.",
                          "\(s.count) HiDPI resolutions unlocked. Pick one in the Resolutions list."))
            }
        }()
        return HStack(alignment: .top, spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(color)
            }
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(NotchPalette.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func sizeTags(_ state: SimpleState) -> some View {
        let sizes: [HiDPISize] = {
            switch state {
            case .unlock(let s), .stale(let s), .notLoaded(let s), .unlocked(let s): return s
            case .nothingMissing: return []
            }
        }()
        if !sizes.isEmpty {
            ScrollView(.vertical, showsIndicators: false) {
                HiDPIChipFlow(spacing: 4, lineSpacing: 4) {
                    ForEach(sizes, id: \.self) { size in
                        Text(size.label)
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                            .foregroundStyle(NotchPalette.textPrimary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func simpleStatus(_ a: HiDPIDisplayAnalysis, state: SimpleState) -> some View {
        let st = hm.status.flatMap { $0.key == a.key ? $0 : nil }
        let showHint: Bool = {
            switch state {
            case .unlock, .stale, .notLoaded: return true
            case .nothingMissing, .unlocked: return false
            }
        }()
        if st != nil || note != nil || showHint {
            statusLine(a)
        }
    }

    private func simpleFooter(_ a: HiDPIDisplayAnalysis, state: SimpleState) -> some View {
        let busy = hm.isBusy
        return HStack(spacing: 6) {
            Button(L("Tự chọn cỡ…", "Choose sizes…")) {
                note = nil
                withAnimation(HoverAnim.layout) { advanced = true }
            }
            .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
            .disabled(busy)
            Spacer(minLength: 6)
            switch state {
            case .unlock(let sizes):
                Button(L("Huỷ", "Cancel")) { close() }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
                lockedPrimary(L("Mở khoá", "Unlock"), disabled: busy) {
                    hm.install(sizes, displayID: displayID)
                }
            case .nothingMissing:
                Button(L("Đóng", "Close")) { close() }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
            case .stale(let sizes):
                removeButton(a, disabled: busy)
                lockedPrimary(L("Sửa lại", "Fix"), disabled: busy) {
                    hm.install(sizes, displayID: displayID)
                }
            case .notLoaded:
                removeButton(a, disabled: busy)
                if hm.canAutoReinitialize(displayID) {
                    Button(L("Kết nối lại", "Reconnect")) {
                        note = nil
                        hm.reconnect(displayID)
                    }
                    .buttonStyle(NotchButtonStyle(.tinted, size: .compact))
                    .disabled(busy)
                }
                Button(L("Xong", "Done")) { close() }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
            case .unlocked:
                removeButton(a, disabled: busy)
                Button(L("Xong", "Done")) { close() }
                    .buttonStyle(NotchButtonStyle(.primary, size: .compact))
            }
        }
    }

    private func removeButton(_ a: HiDPIDisplayAnalysis, disabled: Bool) -> some View {
        Button(L("Gỡ", "Remove")) {
            note = nil
            hm.remove(a.key)
        }
        .buttonStyle(NotchButtonStyle(.destructive, size: .compact))
        .disabled(disabled)
        .help(L("Cần mật khẩu quản trị", "Needs an admin password"))
    }

    private func lockedPrimary(_ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            note = nil
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(title)
            }
        }
        .buttonStyle(NotchButtonStyle(.primary, size: .compact))
        .disabled(disabled)
        .help(L("Cần mật khẩu quản trị", "Needs an admin password"))
    }

    // MARK: Chip cỡ

    private func mergedCandidates(_ a: HiDPIDisplayAnalysis) -> [HiDPICandidate] {
        let known = Set(a.candidates.map(\.size))
        let extra = customSizes.filter { !known.contains($0) }.map { a.candidate(for: $0) }
        return (a.candidates + extra).sorted { $0.size < $1.size }
    }

    private func chipArea(_ a: HiDPIDisplayAnalysis) -> some View {
        ScrollView(.vertical, showsIndicators: true) {
            HiDPIChipFlow(spacing: 4, lineSpacing: 4) {
                ForEach(mergedCandidates(a)) { c in
                    chip(c)
                }
            }
            // Chừa chỗ cho chip phóng nhẹ khi rê chuột, không bị khung cuộn cắt.
            .padding(.vertical, 2)
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func chip(_ c: HiDPICandidate) -> some View {
        Button {
            withAnimation(HoverAnim.interactive) {
                if selection.contains(c.size) {
                    selection.remove(c.size)
                } else {
                    selection.insert(c.size)
                }
            }
            note = nil
        } label: {
            HStack(spacing: 3) {
                if c.alreadyAvailable && !c.installed {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                }
                Text(c.size.label)
                if c.mayNotBeSupported {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(NotchPalette.warning)
                }
            }
        }
        .buttonStyle(NotchChipStyle(selected: selection.contains(c.size), tint: NotchPalette.accent, size: .micro))
        .disabled(!c.selectable || hm.isBusy)
        .accessibilityLabel(c.alreadyAvailable && !c.installed
                            ? L("\(c.size.label), macOS có sẵn", "\(c.size.label), built in")
                            : c.size.label)
    }

    // MARK: Dòng trạng thái

    @ViewBuilder
    private func statusLine(_ a: HiDPIDisplayAnalysis) -> some View {
        let st = hm.status.flatMap { $0.key == a.key ? $0 : nil }
        HStack(alignment: .top, spacing: 5) {
            if let st, st.kind == .working {
                ProgressView().controlSize(.mini)
                Text(st.text)
            } else if let note {
                Image(systemName: note.isError ? "exclamationmark.circle.fill" : "info.circle.fill")
                Text(note.text)
            } else if let st {
                Image(systemName: icon(for: st.kind))
                Text(st.text)
            } else {
                Image(systemName: "lock.fill")
                Text(hint(a))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(statusColor(st))
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func hint(_ a: HiDPIDisplayAnalysis) -> String {
        if CGDisplayIsBuiltin(displayID) != 0 {
            return L("Cần mật khẩu quản trị. Màn hình tích hợp phải khởi động lại máy thì macOS mới nạp.",
                     "Needs an admin password. A built-in display only loads it after a restart.")
        }
        if hm.canAutoReinitialize(displayID) {
            return L("Cần mật khẩu quản trị. Màn hình sẽ tắt rồi bật lại một lần để macOS nạp.",
                     "Needs an admin password. The display will turn off and on once so macOS loads it.")
        }
        return L("Cần mật khẩu quản trị. Cài xong, rút cáp màn hình ra rồi cắm lại.",
                 "Needs an admin password. When it's done, unplug the display cable and plug it back in.")
    }

    private func icon(for kind: HiDPIOverrideManager.Status.Kind) -> String {
        switch kind {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .info, .working: return "info.circle.fill"
        }
    }

    private func statusColor(_ st: HiDPIOverrideManager.Status?) -> Color {
        if let st, st.kind == .working { return NotchPalette.textSecondary }
        if let note { return note.isError ? NotchPalette.destructiveSoftText : NotchPalette.warning }
        guard let st else { return NotchPalette.textMuted }
        switch st.kind {
        case .success: return NotchPalette.positive
        case .warning: return NotchPalette.warning
        case .error: return NotchPalette.destructiveSoftText
        case .info, .working: return NotchPalette.textSecondary
        }
    }

    // MARK: Hàng nút

    private func footer(_ a: HiDPIDisplayAnalysis) -> some View {
        let installedSet = Set(a.installedSizes)
        let hasOverride = !installedSet.isEmpty
        let formatStale = hm.installed[a.key]?.formatIsStale ?? false
        let changed = selection != installedSet || (hasOverride && formatStale)
        let busy = hm.isBusy
        return HStack(spacing: 6) {
            customField(a)
            Text(L("Đã chọn \(selection.count)", "\(selection.count) selected"))
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textMuted)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                if hasOverride {
                    Button(L("Gỡ", "Remove")) {
                        note = nil
                        hm.remove(a.key)
                    }
                    .buttonStyle(NotchButtonStyle(.destructive, size: .compact))
                    .disabled(busy)

                    if a.installedButNotLoaded && hm.canAutoReinitialize(displayID) {
                        Button(L("Kết nối lại", "Reconnect")) {
                            note = nil
                            hm.reconnect(displayID)
                        }
                        .buttonStyle(NotchButtonStyle(.tinted, size: .compact))
                        .disabled(busy)
                    }
                }
                Button((hasOverride && !changed) || busy ? L("Xong", "Done") : L("Huỷ", "Cancel")) {
                    close()
                }
                .buttonStyle(NotchButtonStyle(.secondary, size: .compact))

                Button {
                    note = nil
                    hm.install(selection.sorted(), displayID: displayID)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text(hasOverride ? L("Cập nhật", "Update") : L("Cài", "Install"))
                    }
                }
                .buttonStyle(NotchButtonStyle(.primary, size: .compact))
                .disabled(busy || selection.isEmpty || !changed)
                .help(L("Cần mật khẩu quản trị", "Needs an admin password"))
            }
            .layoutPriority(1)
        }
    }

    private func customField(_ a: HiDPIDisplayAnalysis) -> some View {
        HStack(spacing: 3) {
            numberField($customW, placeholder: L("Rộng", "W")) { addCustom(a) }
            Text("×")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(NotchPalette.textMuted)
            numberField($customH, placeholder: L("Cao", "H")) { addCustom(a) }
            NotchMiniIconButton(symbol: "plus", size: 20, iconSize: 9, help: L("Thêm cỡ tự chọn", "Add a custom size")) {
                addCustom(a)
            }
            .disabled(customW.isEmpty || customH.isEmpty || hm.isBusy)
        }
    }

    private func numberField(_ text: Binding<String>, placeholder: String, onSubmit: @escaping () -> Void) -> some View {
        TextField("", text: text, prompt: Text(placeholder).foregroundStyle(Color.white.opacity(0.32)))
            .textFieldStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(width: 38)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.09)))
            .hoverOutline(cornerRadius: 10)
            .disabled(hm.isBusy)
            .onSubmit(onSubmit)
            .onChange(of: text.wrappedValue) { _, value in
                let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(5))
                if digits != value { text.wrappedValue = digits }
            }
    }

    private func blockedContent(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "info.circle.fill")
                Text(reason)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(NotchPalette.textSecondary)
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                Button(L("Đóng", "Close")) { close() }
                    .buttonStyle(NotchButtonStyle(.secondary, size: .compact))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Hành động

    private func refresh() {
        // Lúc màn hình đang tắt-bật để nạp tệp thì giữ nguyên kết quả cũ, chờ màn hình quay lại.
        guard let d = display else { return }
        lastName = d.name
        let r = hm.analyze(displayID)
        result = r
        if case .ready(let a) = r {
            selection = a.installedSizes.isEmpty ? a.unlockSelection : Set(a.installedSizes)
        }
    }

    private func addCustom(_ a: HiDPIDisplayAnalysis) {
        guard !customW.isEmpty || !customH.isEmpty else { return }
        switch a.validateCustom(widthText: customW, heightText: customH) {
        case .invalid(let msg):
            note = EditorNote(text: msg, isError: true)
        case .ok(let size, let warning):
            if !customSizes.contains(size) && !a.candidates.contains(where: { $0.size == size }) {
                customSizes.append(size)
            }
            withAnimation(HoverAnim.interactive) { _ = selection.insert(size) }
            customW = ""
            customH = ""
            note = warning.map { EditorNote(text: $0, isError: false) }
        }
    }

    private func close() {
        withAnimation(HoverAnim.layout) {
            hm.closeEditor()
        }
    }
}

// MARK: - Bố cục chip tự xuống dòng

struct HiDPIChipFlow: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += s.width
            widest = max(widest, x)
            x += spacing
            lineHeight = max(lineHeight, s.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineHeight = max(lineHeight, s.height)
        }
    }
}

// MARK: - Dấu "+" trong danh sách độ phân giải

/// Đánh dấu nhẹ chế độ HiDPI do tệp ghi đè của Super Notch thêm vào. Nhãn nổi nằm ngang bên phải
/// (không bị khung cuộn của danh sách cắt trên dưới).
struct HiDPIAddedBadge: View {
    @State private var hovered = false

    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 7.5, weight: .heavy))
            .foregroundStyle(NotchPalette.textPrimary)
            .frame(width: 14, height: 14)
            .background(Circle().fill(NotchPalette.accent.opacity(0.32)))
            .overlay(Circle().strokeBorder(NotchPalette.accent.opacity(hovered ? 0.7 : 0.45), lineWidth: 1))
            .overlay(alignment: .leading) {
                if hovered {
                    HoverTag(text: L("Super Notch thêm", "Added by Super Notch"))
                        .offset(x: 20)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                        .allowsHitTesting(false)
                }
            }
            .zIndex(hovered ? 2 : 0)
            .contentShape(Circle())
            .onHover { inside in
                withAnimation(HoverAnim.interactive) { hovered = inside }
            }
            .onDisappear { hovered = false }
            .accessibilityLabel(L("Super Notch thêm", "Added by Super Notch"))
    }
}

// MARK: - Mục trong cửa sổ Cài đặt

/// Danh sách màn hình có tệp HiDPI của Super Notch kèm nút Gỡ (kiểu cửa sổ macOS chuẩn).
struct HiDPIOverrideSettingsSection: View {
    @ObservedObject private var hm = HiDPIOverrideManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Độ phân giải HiDPI bổ sung", "Extra HiDPI resolutions"))
                    .font(.system(size: 13))
                Text(L("Super Notch ghi tệp ghi đè vào /Library/Displays để macOS cho chọn thêm cỡ HiDPI. Mở ở tai thỏ: Màn hình → Phân giải & Hz → Mở khoá HiDPI.",
                       "Super Notch writes an override file in /Library/Displays so macOS offers more HiDPI sizes. Open it from the notch: Display → HiDPI & Refresh → Unlock HiDPI."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if hm.installed.isEmpty {
                Text(L("Chưa cài cho màn hình nào.", "Not installed for any display."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(hm.sortedInstalled) { rec in
                    row(rec)
                }
            }

            if let st = hm.status, st.kind != .working || hm.editorDisplayID == nil {
                HStack(alignment: .top, spacing: 5) {
                    if st.kind == .working {
                        ProgressView().controlSize(.small)
                    }
                    Text(st.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(statusColor(st.kind))
            }
        }
        .onAppear { hm.reloadInstalled() }
    }

    private func row(_ rec: InstalledHiDPIOverride) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "display")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(rec.displayName)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text(rec.formatIsStale
                     ? L("Bản cũ ghi sai định dạng, mở ở tai thỏ để Sửa lại", "Written in an old format; open it in the notch to Fix")
                     : rec.sizes.map(\.label).joined(separator: ", "))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(rec.formatIsStale ? AnyShapeStyle(NotchPalette.warning) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(rec.sizes.map(\.label).joined(separator: ", "))
            }
            Spacer(minLength: 8)
            if hm.busyKey == rec.key {
                ProgressView().controlSize(.small)
            }
            Button(L("Gỡ", "Remove")) {
                hm.remove(rec.key)
            }
            .glassButton(destructive: true)
            .disabled(hm.isBusy)
            .help(L("Cần mật khẩu quản trị", "Needs an admin password"))
        }
    }

    private func statusColor(_ kind: HiDPIOverrideManager.Status.Kind) -> Color {
        switch kind {
        case .success: return NotchPalette.positive
        case .warning: return NotchPalette.warning
        case .error: return NotchPalette.destructive
        case .info, .working: return .secondary
        }
    }
}
