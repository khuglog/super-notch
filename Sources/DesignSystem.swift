// Super Notch — Hệ thống thiết kế UI/UX dùng chung (Single Source of Truth cho nút, menu, hover, press).

import SwiftUI

// MARK: - Token & Animation chuẩn toàn dự án

enum NotchTokens {
    static let iconButtonSize: CGFloat = 30
    static let iconSymbolSize: CGFloat = 13
    static let iconIdleFill: Double = 0.06
    static let iconHoverFill: Double = 0.14
    static let iconPressedFill: Double = 0.22
    static let iconHoverStroke: Double = 0.22
    static let iconHoverScale: CGFloat = 1.06
    static let iconPressedScale: CGFloat = 0.94
    static let hoverTagOffsetY: CGFloat = 30

    static let pillIdleFill: Double = 0.12
    static let pillHoverFill: Double = 0.20
    static let pillPressedFill: Double = 0.26
    static let pillHoverStroke: Double = 0.20
    static let pillHoverScale: CGFloat = 1.03
    static let pillCompactHoverScale: CGFloat = 1.025
    static let pillPressedScale: CGFloat = 0.96

    static let cardHoverScale: CGFloat = 1.01
    static let plainHoverScale: CGFloat = 1.03
    static let cardCornerRadius: CGFloat = 14
}

/// Nhịp animation dùng chung cho hiệu ứng rê chuột & nhấn.
enum HoverAnim {
    static let bounce = Animation.spring(response: 0.24, dampingFraction: 0.84)
    static let chrome = Animation.spring(response: 0.24, dampingFraction: 0.84)
    static let window = Animation.easeOut(duration: 0.14)
}

// MARK: - Bề mặt Tai thỏ (Notch Dark Glass)

/// Nhãn nhỏ nổi dưới nút trên tai thỏ khi rê chuột.
struct HoverTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color(white: 0.16)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
            .foregroundStyle(.white)
    }
}

/// Giao diện hình tròn chuẩn cho cụm nút góc phải trên tai thỏ (Cài đặt, Mẹo dùng, Menu ⋯).
struct NotchIconChrome: View {
    let symbol: String
    let tint: Color
    let hovered: Bool
    var pressed: Bool = false
    var badgeColor: Color? = nil

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: symbol)
                .font(.system(size: NotchTokens.iconSymbolSize, weight: .bold))
                .foregroundStyle(hovered ? Color.white : tint)
                .scaleEffect(pressed ? NotchTokens.iconPressedScale : (hovered ? NotchTokens.iconHoverScale : 1))
                .rotationEffect(.degrees(symbol.hasPrefix("gearshape") && hovered ? 45 : 0))
                .frame(width: NotchTokens.iconButtonSize, height: NotchTokens.iconButtonSize)
                .background(
                    Circle().fill(
                        Color.white.opacity(
                            pressed ? NotchTokens.iconPressedFill : (hovered ? NotchTokens.iconHoverFill : NotchTokens.iconIdleFill)
                        )
                    )
                )
                .overlay(
                    Circle().strokeBorder(
                        Color.white.opacity(hovered ? NotchTokens.iconHoverStroke : 0),
                        lineWidth: 1
                    )
                )
                .shadow(color: .white.opacity(hovered ? 0.12 : 0), radius: hovered ? 6 : 0)

            if let badgeColor {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(Color.black.opacity(0.85), lineWidth: 1.2))
                    .offset(x: -1, y: 1)
            }
        }
        .frame(width: NotchTokens.iconButtonSize, height: NotchTokens.iconButtonSize)
    }
}

private struct NotchIconPressStyle: ButtonStyle {
    let symbol: String
    let tint: Color
    let hovered: Bool
    let badgeColor: Color?

    func makeBody(configuration: Configuration) -> some View {
        NotchIconChrome(
            symbol: symbol,
            tint: tint,
            hovered: hovered,
            pressed: configuration.isPressed,
            badgeColor: badgeColor
        )
        .contentShape(Circle())
    }
}

/// Nút tròn chuẩn trên góc phải tai thỏ: phóng nhẹ, sáng nền/viền, lún khi bấm và hiện HoverTag.
struct NotchIconButton: View {
    let symbol: String
    let tint: Color
    let name: String
    var badgeColor: Color? = nil
    /// Nút sát mép phải: nhãn canh phải cho khỏi bị mép tai thỏ cắt.
    var tagAlignment: Alignment = .bottom
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(NotchIconPressStyle(symbol: symbol, tint: tint, hovered: hovered, badgeColor: badgeColor))
        .overlay(alignment: tagAlignment) {
            if hovered {
                HoverTag(text: name)
                    .offset(y: NotchTokens.hoverTagOffsetY)
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
                    .allowsHitTesting(false)
            }
        }
        .zIndex(hovered ? 2 : 0)
        .onHover { inside in
            withAnimation(HoverAnim.chrome) { hovered = inside }
        }
        .onDisappear { hovered = false }
        .accessibilityLabel(name)
    }
}

/// Nút tròn mở Menu chuẩn trên tai thỏ (đồng bộ 100% hiệu ứng hover & HoverTag với NotchIconButton).
struct NotchIconMenu<MenuContent: View>: View {
    let symbol: String
    let tint: Color
    let name: String
    var badgeColor: Color? = nil
    var tagAlignment: Alignment = .bottomTrailing
    @ViewBuilder let content: () -> MenuContent

    @State private var hovered = false

    var body: some View {
        Menu {
            content()
        } label: {
            EmptyView()
        }
        .menuStyle(.button)
        .buttonStyle(NotchIconPressStyle(symbol: symbol, tint: tint, hovered: hovered, badgeColor: badgeColor))
        .menuIndicator(.hidden)
        .fixedSize()
        .overlay(alignment: tagAlignment) {
            if hovered {
                HoverTag(text: name)
                    .offset(y: NotchTokens.hoverTagOffsetY)
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
                    .allowsHitTesting(false)
            }
        }
        .zIndex(hovered ? 2 : 0)
        .onHover { inside in
            withAnimation(HoverAnim.chrome) { hovered = inside }
        }
        .onDisappear { hovered = false }
        .accessibilityLabel(name)
    }
}

/// Nút viên thuốc chuẩn trên tai thỏ & Bảng lớn: rê chuột thì sáng hơn và nhích to, bấm thì lún xuống.
struct PillButton: ButtonStyle {
    var prominent = false
    var tint: Color? = nil
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration, prominent: prominent, tint: tint, compact: compact)
    }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let tint: Color?
    let compact: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let accent = tint ?? Color.accentColor
        let activeHover = hovered && enabled
        let idleOpacity: Double = configuration.isPressed
            ? NotchTokens.pillPressedFill
            : (activeHover ? NotchTokens.pillHoverFill : NotchTokens.pillIdleFill)
        let fillColor: Color = prominent ? accent : Color.white.opacity(idleOpacity)
        let strokeColor: Color = Color.white.opacity(activeHover ? NotchTokens.pillHoverStroke : 0)
        let hoverScale: CGFloat = compact ? NotchTokens.pillCompactHoverScale : NotchTokens.pillHoverScale
        let scale: CGFloat = configuration.isPressed ? NotchTokens.pillPressedScale : (activeHover ? hoverScale : 1)
        let shadowColor: Color = (prominent ? accent : Color.white).opacity(activeHover ? 0.25 : 0)
        let shadowRadius: CGFloat = activeHover ? 4 : 0
        let fontSize: CGFloat = compact ? 10.5 : 11
        let hPad: CGFloat = compact ? 8 : 11
        let vPad: CGFloat = compact ? 5 : 6
        return configuration.label
            .font(.system(size: fontSize, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .background(Capsule().fill(fillColor))
            .overlay(Capsule().strokeBorder(strokeColor, lineWidth: 1))
            .brightness(prominent && activeHover ? 0.08 : 0)
            .foregroundStyle(.white)
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(scale)
            .shadow(color: shadowColor, radius: shadowRadius)
            .contentShape(Capsule())
            .onHover { inside in withAnimation(HoverAnim.bounce) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Nút viên thuốc mở Menu chuẩn trên tai thỏ (đồng bộ y hệt PillButton về hover, viền, phóng to & bóng).
struct NotchPillMenu<MenuContent: View>: View {
    let title: String
    var symbol: String? = nil
    var showChevron = true
    var compact = false
    var prominent = false
    var tint: Color? = nil
    @ViewBuilder let content: () -> MenuContent

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 9.5 : 10, weight: .semibold))
                }
                Text(title)
                    .monospacedDigit()
                    .lineLimit(1)
                if showChevron {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .opacity(0.78)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(PillButton(prominent: prominent, tint: tint, compact: compact))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
    }
}

/// Giao thức chung cho mọi mục con bên trong các tab Tai thỏ.
protocol NotchSubTabItem: Identifiable, Hashable {
    var title: String { get }
    var symbol: String { get }
}

/// Thanh chuyển sub-tab dùng chung trên Tai thỏ (Chụp ảnh/Quay hình, Màn hình, Pin/Hệ thống, Dọn dẹp, Hẹn giờ).
struct NotchSubTabBar<Item: NotchSubTabItem>: View {
    let items: [Item]
    @Binding var selection: Item
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items) { tab in
                let selected = selection == tab
                Button {
                    withAnimation(HoverAnim.bounce) {
                        selection = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(selected ? tint.opacity(0.24) : Color.white.opacity(0.07)))
                    .overlay(Capsule().strokeBorder(selected ? tint.opacity(0.45) : Color.clear, lineWidth: 1))
                    .foregroundStyle(selected ? tint : .white.opacity(0.75))
                    .contentShape(Capsule())
                }
                .buttonStyle(HoverPlain(scale: NotchTokens.pillHoverScale))
                .accessibilityLabel(tab.title)
            }
        }
    }
}

/// Nút icon tròn nhỏ chuẩn bên trong nội dung Tai thỏ (Đóng, Xoá, Làm mới, Mở Bảng lớn, Đảo ngôn ngữ…).
struct NotchMiniIconButton: View {
    let symbol: String
    var size: CGFloat = 24
    var iconSize: CGFloat = 10.5
    var weight: Font.Weight = .bold
    var foreground: Color = .white
    var fillOpacity: Double = 0.09
    var scale: CGFloat = 1.06
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        let btn = Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: weight))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white.opacity(fillOpacity)))
                .contentShape(Circle())
        }
        .buttonStyle(HoverPlain(scale: scale))

        if let help {
            btn.help(help).accessibilityLabel(help)
        } else {
            btn
        }
    }
}

/// Menu cấp quyền Ghi màn hình dùng chung cho Capture & Display PiP trên Tai thỏ.
struct ScreenRecordingPermissionMenu: View {
    var title: String = L("Cấp quyền Ghi MH", "Allow Screen Capture")
    var collapseNotch: Bool = true

    var body: some View {
        NotchPillMenu(
            title: title,
            symbol: "lock.open",
            compact: true,
            prominent: true,
            tint: .orange
        ) {
            Button(L("Đặt lại quyền cũ & cấp lại…", "Reset & Re-grant…")) {
                PermissionCenter.shared.resetScreenRecordingAndPrompt(collapseNotch: collapseNotch)
            }
            Button(L("Mở Cài đặt Ghi màn hình…", "Open Screen Recording Settings…")) {
                PermissionCenter.shared.requestScreenRecording(collapseNotch: collapseNotch)
            }
            Button(L("Khởi động lại Super Notch", "Relaunch Super Notch")) {
                PermissionCenter.relaunchApp()
            }
        }
    }
}

/// Thay cho .plain: nút không nền nhưng luôn có phản hồi sáng lên, nhích nhẹ và lún khi nhấn.
struct HoverPlain: ButtonStyle {
    var scale: CGFloat = NotchTokens.plainHoverScale
    func makeBody(configuration: Configuration) -> some View {
        HoverPlainBody(configuration: configuration, scale: scale)
    }
}

private struct HoverPlainBody: View {
    let configuration: ButtonStyleConfiguration
    let scale: CGFloat
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let clampedScale = min(scale, 1.06)
        configuration.label
            .brightness(hovered && enabled ? 0.12 : 0)
            .scaleEffect(configuration.isPressed ? 0.96 : (hovered && enabled ? clampedScale : 1))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .onHover { inside in withAnimation(HoverAnim.bounce) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

struct HoverOutline: ViewModifier {
    var cornerRadius: CGFloat = 10
    @State private var hovered = false
    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.white.opacity(hovered ? 0.28 : 0), lineWidth: 1))
            .shadow(color: .white.opacity(hovered ? 0.12 : 0), radius: hovered ? 6 : 0)
            .onHover { inside in withAnimation(.easeOut(duration: 0.18)) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Hiệu ứng nảy nhẹ cho thành phần phụ không phải Button chuẩn (vd: vùng kéo thả, nhãn lọc).
struct HoverPop: ViewModifier {
    var scale: CGFloat = 1.03
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .brightness(hovered && enabled ? 0.10 : 0)
            .scaleEffect(hovered && enabled ? min(scale, 1.05) : 1)
            .shadow(color: .white.opacity(hovered && enabled ? 0.18 : 0), radius: hovered && enabled ? 4 : 0)
            .onHover { inside in withAnimation(HoverAnim.bounce) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Thẻ / ô thông tin: rê chuột thì nền sáng hơn, có viền màu nhấn và nhích nhẹ không tràn khung.
struct HoverCard: ViewModifier {
    var cornerRadius: CGFloat = NotchTokens.cardCornerRadius
    var tint: Color = .white
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(tint.opacity(hovered ? 0.32 : 0), lineWidth: 1)
            )
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(hovered ? 0.05 : 0))
            )
            .scaleEffect(hovered ? NotchTokens.cardHoverScale : 1)
            .shadow(color: .black.opacity(hovered ? 0.28 : 0), radius: hovered ? 6 : 0, y: hovered ? 2 : 0)
            .onHover { inside in withAnimation(HoverAnim.bounce) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

extension View {
    func hoverCard(cornerRadius: CGFloat = NotchTokens.cardCornerRadius, tint: Color = .white) -> some View {
        modifier(HoverCard(cornerRadius: cornerRadius, tint: tint))
    }
    func hoverPop(scale: CGFloat = 1.03) -> some View { modifier(HoverPop(scale: scale)) }
    /// Ô gõ chữ / vùng kéo thả: không phóng to để tránh lệch bố cục, hiện viền sáng khi rê chuột.
    func hoverOutline(cornerRadius: CGFloat = 10) -> some View { modifier(HoverOutline(cornerRadius: cornerRadius)) }
}

// MARK: - Bề mặt Cửa sổ macOS chuẩn (Cài đặt, Editor, Popover)

/// Nút chữ chuẩn trong cửa sổ Cài đặt, trình sửa ảnh & hộp thoại.
struct AdaptiveButtonStyle: ButtonStyle {
    let prominent: Bool
    var fullWidth: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        AdaptiveButtonBody(configuration: configuration, prominent: prominent, fullWidth: fullWidth)
    }
}

private struct AdaptiveButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let fullWidth: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        labelView
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        prominent
                            ? Color.accentColor.opacity(configuration.isPressed ? 0.78 : (activeHover ? 0.88 : 1.0))
                            : Color.primary.opacity(configuration.isPressed ? 0.18 : (activeHover ? 0.13 : 0.08))
                    )
            }
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(activeHover ? 0.24 : 0.14), lineWidth: 1)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { inside in withAnimation(HoverAnim.window) { hovered = inside } }
            .onDisappear { hovered = false }
    }

    @ViewBuilder
    private var labelView: some View {
        let base = configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
        if fullWidth {
            base
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        } else {
            base
                .fixedSize()
        }
    }
}

struct GlassButton: ViewModifier {
    let prominent: Bool
    let fullWidth: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        content.buttonStyle(AdaptiveButtonStyle(prominent: prominent, fullWidth: fullWidth))
    }
}

extension View {
    func glassButton(prominent: Bool = false, fullWidth: Bool = false) -> some View {
        modifier(GlassButton(prominent: prominent, fullWidth: fullWidth))
    }
}

/// Nút icon vuông/bo góc dùng trong cửa sổ Cài đặt, Popover, Thanh công cụ Editor (Undo, Redo, Xoá, Khôi phục…).
struct WindowIconButtonStyle: ButtonStyle {
    var size: CGFloat = 26
    var cornerRadius: CGFloat = 6
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        WindowIconButtonBody(configuration: configuration, size: size, cornerRadius: cornerRadius, destructive: destructive)
    }
}

private struct WindowIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let cornerRadius: CGFloat
    let destructive: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        let fillOpacity: Double = configuration.isPressed ? 0.18 : (activeHover ? 0.10 : 0)
        configuration.label
            .foregroundStyle(destructive && activeHover ? Color.red : (destructive ? Color.red.opacity(0.85) : Color.primary))
            .frame(minWidth: size, minHeight: size)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(destructive ? Color.red.opacity(activeHover || configuration.isPressed ? 0.16 : 0) : Color.primary.opacity(fillOpacity))
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(enabled ? 1 : 0.38)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { inside in withAnimation(HoverAnim.window) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Nút chọn trạng thái trong thanh công cụ cửa sổ (công cụ vẽ, nét bút…).
struct WindowSelectableIconStyle: ButtonStyle {
    let selected: Bool
    var size: CGFloat = 28
    var cornerRadius: CGFloat = 7
    var accent: Color = .accentColor
    var subtleSelected: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        WindowSelectableIconBody(
            configuration: configuration,
            selected: selected,
            size: size,
            cornerRadius: cornerRadius,
            accent: accent,
            subtleSelected: subtleSelected
        )
    }
}

private struct WindowSelectableIconBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let size: CGFloat
    let cornerRadius: CGFloat
    let accent: Color
    let subtleSelected: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        let bgColor: Color = {
            if selected {
                return subtleSelected
                    ? accent.opacity(activeHover ? 0.24 : 0.16)
                    : accent.opacity(activeHover ? 0.88 : 1.0)
            }
            if configuration.isPressed { return Color.primary.opacity(0.16) }
            if activeHover { return Color.primary.opacity(0.10) }
            return Color.clear
        }()
        let fgColor: Color = selected && !subtleSelected ? .white : (selected ? accent : .primary)

        configuration.label
            .foregroundStyle(fgColor)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(bgColor))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { inside in withAnimation(HoverAnim.window) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Hàng bấm được kéo dài toàn chiều rộng trong cửa sổ Cài đặt & Popover (Menu bar row, Accordion card header…).
struct WindowRowButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        WindowRowButtonBody(configuration: configuration, cornerRadius: cornerRadius)
    }
}

private struct WindowRowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let cornerRadius: CGFloat
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (activeHover ? 0.07 : 0)))
            )
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(HoverAnim.window) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}
