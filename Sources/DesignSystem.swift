// Super Notch — Hệ thống thiết kế UI/UX dùng chung (Single Source of Truth cho nút, menu, hover, press).

import SwiftUI

// MARK: - Bảng màu ngữ nghĩa chuẩn Apple HIG + 60-30-10 (Single Source of Truth toàn app)

/// Quy tắc phối màu thống nhất (60% Nền tối / 30% Khung kính trung tính / 10% 1 Màu nhấn duy nhất + 3 trạng thái):
/// - `neutral` (30%): khung kính, icon tiêu đề thẻ, nút phụ, thông báo tĩnh (Cut ⌘X, Rút sạc > 20%, OSD).
/// - `accent` (10%): MỘT màu nhấn thống nhất theo hệ thống macOS (Color.accentColor) cho mọi điểm tương tác đang chọn & CTA chính.
/// - `positive` (#30D158): sạc / pin đầy, mức pin ổn định trong biểu đồ, có mạng, kết nối, xác nhận xong.
/// - `warning` (#FF9F0A): pin yếu 11–20%, tạm dừng sạc, nhiệt ấm/nóng, quá tải 70–89%, chế độ đang giữ (Hẹn giờ, Giữ thức, LPM, Khoá phím, Paste Stack).
/// - `destructive` (#FF453A): quay / thu âm trực tiếp, pin <= 10%, quá nóng, >= 90%, mất mạng, xoá / dừng / thoát.
enum NotchPalette {
    static let neutral = Color.white
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.62)
    static let textMuted = Color.white.opacity(0.42)

    static let accent = Color.accentColor
    static let info = Color.accentColor
    static let windowAccent = Color.accentColor
    static let positive = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let warning = Color(red: 1.0, green: 0.62, blue: 0.04)
    static let destructive = Color(red: 1.0, green: 0.27, blue: 0.23)
    static let destructiveSoftText = Color(red: 1.0, green: 0.45, blue: 0.42)

    static func batteryColor(
        percent: Int,
        charging: Bool = false,
        pausedLimit: Bool = false,
        onNotch: Bool = true
    ) -> Color {
        if pausedLimit { return warning }
        if charging { return positive }
        if percent <= 10 { return destructive }
        if percent <= 20 { return warning }
        return onNotch ? textPrimary : .primary
    }

    static func loadColor(fraction: Double) -> Color {
        if fraction >= 0.90 { return destructive }
        if fraction >= 0.70 { return warning }
        return accent
    }
}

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

/// Nhịp animation 3 cấp thống nhất toàn dự án:
/// - `micro`: cửa sổ macOS, hàng danh sách, chuyển trạng thái nhỏ.
/// - `interactive`: mọi nút bấm, chip, pill, mini icon, thẻ trên tai thỏ.
/// - `layout`: chuyển tab con, thanh lọc, thanh công cụ chọn nhiều, Bảng lớn.
/// - `drop`: chỉ cho một chuyển động: icon mục vừa chọn rơi từ cánh tai thỏ xuống viên thuốc nổi bật (có nảy nhẹ).
enum HoverAnim {
    static let micro = Animation.easeOut(duration: 0.14)
    static let interactive = Animation.spring(response: 0.22, dampingFraction: 0.84)
    static let layout = Animation.spring(response: 0.30, dampingFraction: 0.86)
    static let drop = Animation.spring(response: 0.36, dampingFraction: 0.62)

    static let bounce = interactive
    static let chrome = interactive
    static let window = micro
}

/// 5 cấp độ phân cấp thị giác cho nút bấm trên bề mặt Tai thỏ & Bảng lớn.
enum NotchButtonTier {
    /// Nút hành động chính nổi bật nhất (tối đa 1 nút mỗi thẻ/thanh).
    case primary
    /// Nút nhấn màu nhẹ (translucent tint), dùng cho hành động phụ quan trọng (Sửa mới nhất, Biểu đồ lớn…).
    case tinted
    /// Nút phụ trung tính dạng kính mờ.
    case secondary
    /// Nút hành động nguy hiểm dạng kính đỏ dịu (Xoá, Bỏ…).
    case destructive
    /// Nút hành động nguy hiểm nổi bật toàn phần (Dừng quay, Xác nhận xoá).
    case destructivePrimary
}

/// 3 kích cỡ chuẩn cho nút & chip trên Tai thỏ.
enum NotchControlSize {
    case regular
    case compact
    case micro

    var fontSize: CGFloat {
        switch self {
        case .regular: return 11.5
        case .compact: return 10.5
        case .micro: return 10
        }
    }

    var hPadding: CGFloat {
        switch self {
        case .regular: return 11
        case .compact: return 9
        case .micro: return 7.5
        }
    }

    var vPadding: CGFloat {
        switch self {
        case .regular: return 5.5
        case .compact: return 4.5
        case .micro: return 3.5
        }
    }

    var hoverScale: CGFloat {
        switch self {
        case .regular, .compact: return 1.025
        case .micro: return 1.02
        }
    }
}

// MARK: - Số đọc ổn định bề ngang (dùng chung cả Tai thỏ & Cửa sổ)

/// Số liệu thay đổi liên tục (tốc độ tải, %, px, bộ đếm) mà bề ngang không được nhảy theo từng chữ số.
/// Giữ chỗ bằng `template` (chuỗi mẫu dài nhất có thể, dùng chữ số `8`) nên khung bên ngoài (tai thỏ gọn,
/// hàng chip, thẻ) không co giãn khi giá trị đổi; nếu giá trị thật dài hơn mẫu thì vẫn nở ra, không bị cắt.
/// Font đặt từ bên ngoài (`.font(...)`) để chuỗi mẫu và chuỗi thật luôn cùng cỡ.
struct NumericReadout: View {
    let text: String
    let template: String
    var alignment: Alignment = .trailing

    /// Mẫu chung cho tốc độ dạng `ByteCountFormatter` / `SystemMonitor.speed` ("950 KB/s", "123,4 MB/s").
    static let speedTemplate = "888.8 MB/s"
    static let percentTemplate = "100%"

    /// Mẫu suy ra từ chính chuỗi: mỗi cụm chữ số thành ít nhất `minDigits` chữ `8`
    /// ("2 giờ 5 phút" → "8 giờ 88 phút", "7%" → "88%") để bề ngang chỉ đổi khi cấu trúc chuỗi đổi.
    static func digitTemplate(_ s: String, minDigits: Int = 2) -> String {
        var out = ""
        var run = 0
        func flush() {
            if run > 0 { out += String(repeating: "8", count: max(run, minDigits)) }
            run = 0
        }
        for ch in s {
            if ch.isASCII && ch.isNumber { run += 1 } else { flush(); out.append(ch) }
        }
        flush()
        return out
    }

    var body: some View {
        ZStack(alignment: alignment) {
            Text(template).hidden()
            Text(text)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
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
    /// Đường kính nút tròn (mặc định 30; hai cánh tai thỏ dùng 26 cho cùng cỡ với các mục).
    var size: CGFloat = NotchTokens.iconButtonSize
    /// Vùng bấm (mặc định = size). Hàng cánh tai thỏ cho vùng bấm cao hết dải để rê sát mép màn hình vẫn trúng.
    var hitSize: CGSize? = nil

    var body: some View {
        let hit = hitSize ?? CGSize(width: size, height: size)
        return ZStack(alignment: .topTrailing) {
            Image(systemName: symbol)
                .font(.system(size: NotchTokens.iconSymbolSize, weight: .bold))
                .foregroundStyle(hovered ? Color.white : tint)
                .scaleEffect(pressed ? NotchTokens.iconPressedScale : (hovered ? NotchTokens.iconHoverScale : 1))
                .rotationEffect(.degrees(symbol.hasPrefix("gearshape") && hovered ? 45 : 0))
                .frame(width: size, height: size)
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
        .frame(width: size, height: size)
        .frame(width: hit.width, height: hit.height)
    }
}

private struct NotchIconPressStyle: ButtonStyle {
    let symbol: String
    let tint: Color
    let hovered: Bool
    let badgeColor: Color?
    var size: CGFloat = NotchTokens.iconButtonSize
    var hitSize: CGSize? = nil

    func makeBody(configuration: Configuration) -> some View {
        NotchIconChrome(
            symbol: symbol,
            tint: tint,
            hovered: hovered,
            pressed: configuration.isPressed,
            badgeColor: badgeColor,
            size: size,
            hitSize: hitSize
        )
        .contentShape(hitSize == nil ? AnyShape(Circle()) : AnyShape(Rectangle()))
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
    var size: CGFloat = NotchTokens.iconButtonSize
    var hitSize: CGSize? = nil
    var tagOffsetY: CGFloat = NotchTokens.hoverTagOffsetY
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(NotchIconPressStyle(symbol: symbol, tint: tint, hovered: hovered, badgeColor: badgeColor, size: size, hitSize: hitSize))
        .overlay(alignment: tagAlignment) {
            if hovered {
                HoverTag(text: name)
                    .offset(y: tagOffsetY)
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
    var size: CGFloat = NotchTokens.iconButtonSize
    var hitSize: CGSize? = nil
    var tagOffsetY: CGFloat = NotchTokens.hoverTagOffsetY
    @ViewBuilder let content: () -> MenuContent

    @State private var hovered = false

    var body: some View {
        Menu {
            content()
        } label: {
            EmptyView()
        }
        .menuStyle(.button)
        .buttonStyle(NotchIconPressStyle(symbol: symbol, tint: tint, hovered: hovered, badgeColor: badgeColor, size: size, hitSize: hitSize))
        .menuIndicator(.hidden)
        .fixedSize()
        .overlay(alignment: tagAlignment) {
            if hovered {
                HoverTag(text: name)
                    .offset(y: tagOffsetY)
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

/// Kiểu nút viên thuốc chuẩn theo 5 cấp độ & 3 kích cỡ trên Tai thỏ / Bảng lớn.
struct NotchButtonStyle: ButtonStyle {
    let tier: NotchButtonTier
    var tint: Color? = nil
    var size: NotchControlSize = .regular

    init(_ tier: NotchButtonTier = .secondary, tint: Color? = nil, size: NotchControlSize = .regular) {
        self.tier = tier
        self.tint = tint
        self.size = size
    }

    func makeBody(configuration: Configuration) -> some View {
        NotchButtonBody(configuration: configuration, tier: tier, tint: tint, size: size)
    }
}

private struct NotchButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let tier: NotchButtonTier
    let tint: Color?
    let size: NotchControlSize
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let isNeutralTinted = (tier == .tinted && tint == .white)
        let accent = tint ?? NotchPalette.accent
        let activeHover = hovered && enabled
        let pressed = configuration.isPressed && enabled

        let fillColor: Color = {
            if isNeutralTinted {
                return Color.white.opacity(pressed ? 0.30 : (activeHover ? 0.24 : 0.16))
            }
            switch tier {
            case .primary:
                return accent
            case .tinted:
                return accent.opacity(pressed ? 0.34 : (activeHover ? 0.28 : 0.20))
            case .secondary:
                return Color.white.opacity(pressed ? NotchTokens.pillPressedFill : (activeHover ? NotchTokens.pillHoverFill : NotchTokens.pillIdleFill))
            case .destructive:
                return NotchPalette.destructive.opacity(pressed ? 0.36 : (activeHover ? 0.28 : 0.18))
            case .destructivePrimary:
                return NotchPalette.destructive
            }
        }()

        let strokeColor: Color = {
            if isNeutralTinted {
                return Color.white.opacity(activeHover ? 0.50 : 0.30)
            }
            switch tier {
            case .primary:
                return Color.white.opacity(activeHover ? 0.30 : 0.16)
            case .tinted:
                return accent.opacity(activeHover ? 0.68 : 0.45)
            case .secondary:
                return Color.white.opacity(activeHover ? NotchTokens.pillHoverStroke : 0.08)
            case .destructive:
                return NotchPalette.destructive.opacity(activeHover ? 0.65 : 0.38)
            case .destructivePrimary:
                return Color.white.opacity(activeHover ? 0.28 : 0.14)
            }
        }()

        let fgColor: Color = {
            if isNeutralTinted { return .white }
            switch tier {
            case .primary, .secondary, .destructivePrimary:
                return .white
            case .tinted:
                return (tint == nil || tint == NotchPalette.accent) ? .white : accent
            case .destructive:
                return NotchPalette.destructiveSoftText
            }
        }()

        let glowColor: Color = {
            if isNeutralTinted {
                return Color.white.opacity(activeHover ? 0.16 : 0)
            }
            switch tier {
            case .primary, .tinted:
                return accent.opacity(activeHover ? (tier == .primary ? 0.32 : 0.22) : 0)
            case .destructive, .destructivePrimary:
                return NotchPalette.destructive.opacity(activeHover ? 0.28 : 0)
            case .secondary:
                return Color.white.opacity(activeHover ? 0.14 : 0)
            }
        }()

        let scale: CGFloat = pressed ? NotchTokens.pillPressedScale : (activeHover ? size.hoverScale : 1)
        let brightnessBoost: Double = {
            guard activeHover, !isNeutralTinted else { return 0 }
            switch tier {
            case .primary, .destructivePrimary: return 0.07
            case .tinted, .destructive: return 0.06
            case .secondary: return 0
            }
        }()

        return configuration.label
            .font(.system(size: size.fontSize, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, size.hPadding)
            .padding(.vertical, size.vPadding)
            .background(Capsule().fill(fillColor))
            .overlay(Capsule().strokeBorder(strokeColor, lineWidth: 1))
            .brightness(brightnessBoost)
            .foregroundStyle(fgColor)
            .opacity(enabled ? 1 : 0.42)
            .scaleEffect(scale)
            .shadow(color: glowColor, radius: activeHover ? 6 : 0, y: activeHover ? 1 : 0)
            .contentShape(Capsule())
            .onHover { inside in withAnimation(HoverAnim.interactive) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Nút viên thuốc chuẩn trên tai thỏ & Bảng lớn (wrapper tương thích cho `NotchButtonStyle`).
struct PillButton: ButtonStyle {
    var prominent = false
    var tint: Color? = nil
    var compact = false
    var tier: NotchButtonTier? = nil
    func makeBody(configuration: Configuration) -> some View {
        let resolvedTier = tier ?? (prominent ? .primary : .secondary)
        let resolvedSize: NotchControlSize = compact ? .compact : .regular
        return NotchButtonStyle(resolvedTier, tint: tint, size: resolvedSize).makeBody(configuration: configuration)
    }
}

/// Nút viên thuốc mở Menu chuẩn trên tai thỏ (đồng bộ y hệt NotchButtonStyle về hover, viền, phóng to & bóng).
struct NotchPillMenu<MenuContent: View>: View {
    let title: String
    var symbol: String? = nil
    var showChevron = true
    var compact = false
    var prominent = false
    var tint: Color? = nil
    var tier: NotchButtonTier? = nil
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
        .buttonStyle(PillButton(prominent: prominent, tint: tint, compact: compact, tier: tier))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
    }
}

/// Chip chọn / lọc / preset chuẩn trên Tai thỏ & Bảng lớn (Cấp 5a).
struct NotchChipStyle: ButtonStyle {
    let selected: Bool
    var tint: Color = NotchPalette.accent
    var size: NotchControlSize = .compact
    var fixedWidth: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        NotchChipBody(configuration: configuration, selected: selected, tint: tint, size: size, fixedWidth: fixedWidth)
    }
}

private struct NotchChipBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let tint: Color
    let size: NotchControlSize
    let fixedWidth: CGFloat?
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        let pressed = configuration.isPressed && enabled
        let isNeutral = tint == .white

        let fillColor: Color = {
            if selected {
                if isNeutral {
                    return Color.white.opacity(pressed ? 0.35 : (activeHover ? 0.30 : 0.24))
                }
                return tint.opacity(pressed ? 0.36 : (activeHover ? 0.30 : 0.24))
            }
            return Color.white.opacity(pressed ? 0.21 : (activeHover ? 0.15 : 0.08))
        }()

        let strokeColor: Color = {
            if selected {
                return isNeutral
                    ? Color.white.opacity(activeHover ? 0.48 : 0.32)
                    : tint.opacity(activeHover ? 0.75 : 0.52)
            }
            return Color.white.opacity(activeHover ? 0.22 : 0.09)
        }()

        let fgColor: Color = {
            if selected {
                return (isNeutral || tint == NotchPalette.accent) ? .white : tint
            }
            return Color.white.opacity(activeHover ? 0.96 : 0.76)
        }()

        let labelBase = configuration.label
            .font(.system(size: size.fontSize, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)

        return Group {
            if let fixedWidth {
                // Ô cố định (lưới preset): chữ dài (bản dịch) thu nhỏ nhẹ thay vì bị cắt "…".
                labelBase
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 4)
                    .frame(width: fixedWidth, height: size == .micro ? 22 : 26)
            } else {
                labelBase
                    .fixedSize()
                    .padding(.horizontal, size.hPadding)
                    .padding(.vertical, size.vPadding)
            }
        }
        .background(Capsule().fill(fillColor))
        .overlay(Capsule().strokeBorder(strokeColor, lineWidth: 1))
        .foregroundStyle(fgColor)
        .opacity(enabled ? 1 : 0.42)
        .scaleEffect(pressed ? 0.96 : (activeHover ? 1.02 : 1))
        .shadow(color: (selected && !isNeutral && activeHover) ? tint.opacity(0.22) : .clear, radius: 5)
        .contentShape(Capsule())
        .onHover { inside in withAnimation(HoverAnim.interactive) { hovered = inside } }
        .onDisappear { hovered = false }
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
    var tint: Color = NotchPalette.accent

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items) { tab in
                let selected = selection == tab
                Button {
                    withAnimation(HoverAnim.layout) {
                        selection = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(tab.title)
                    }
                }
                .buttonStyle(NotchChipStyle(selected: selected, tint: tint, size: .compact))
                .accessibilityLabel(tab.title)
            }
        }
    }
}

private struct NotchMiniIconButtonStyle: ButtonStyle {
    let size: CGFloat
    let tint: Color?
    let prominent: Bool
    let overlay: Bool
    let fillOpacity: Double
    let scale: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        NotchMiniIconBody(
            configuration: configuration,
            size: size,
            tint: tint,
            prominent: prominent,
            overlay: overlay,
            fillOpacity: fillOpacity,
            scale: scale
        )
    }
}

private struct NotchMiniIconBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let tint: Color?
    let prominent: Bool
    let overlay: Bool
    let fillOpacity: Double
    let scale: CGFloat
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        let pressed = configuration.isPressed && enabled

        let bg: Color = {
            if overlay {
                return Color.black.opacity(pressed ? 0.92 : (activeHover ? 0.86 : 0.72))
            }
            if let tint {
                if prominent { return tint }
                return tint.opacity(pressed ? 0.36 : (activeHover ? 0.30 : 0.20))
            }
            let hoverOp = min(fillOpacity + 0.10, 0.24)
            let pressOp = min(fillOpacity + 0.18, 0.32)
            return Color.white.opacity(pressed ? pressOp : (activeHover ? hoverOp : fillOpacity))
        }()

        let stroke: Color = {
            if overlay {
                return (tint ?? .white).opacity(activeHover ? 0.45 : 0.24)
            }
            if let tint {
                if prominent { return Color.white.opacity(activeHover ? 0.35 : 0.14) }
                return tint.opacity(activeHover ? 0.60 : 0.32)
            }
            return Color.white.opacity(activeHover ? 0.26 : 0)
        }()

        return configuration.label
            .frame(width: size, height: size)
            .background(Circle().fill(bg))
            .overlay(Circle().strokeBorder(stroke, lineWidth: 1))
            .brightness(prominent && activeHover ? 0.08 : 0)
            .opacity(enabled ? 1 : 0.42)
            .scaleEffect(pressed ? 0.93 : (activeHover ? min(scale, 1.06) : 1))
            .shadow(color: (tint ?? .white).opacity(activeHover ? (prominent ? 0.30 : 0.16) : 0), radius: activeHover ? 5 : 0)
            .contentShape(Circle())
            .onHover { inside in withAnimation(HoverAnim.interactive) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Nút icon tròn nhỏ chuẩn bên trong nội dung Tai thỏ và thanh công cụ nổi (Đóng, Xoá, Làm mới, Mở Bảng lớn…).
struct NotchMiniIconButton: View {
    let symbol: String
    var size: CGFloat = 24
    var iconSize: CGFloat = 10.5
    var weight: Font.Weight = .bold
    var foreground: Color = .white
    var tint: Color? = nil
    var prominent: Bool = false
    var overlay: Bool = false
    var fillOpacity: Double = 0.09
    var scale: CGFloat = 1.05
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        let btn = Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: weight))
                .foregroundStyle(foreground)
        }
        .buttonStyle(NotchMiniIconButtonStyle(
            size: size,
            tint: tint,
            prominent: prominent,
            overlay: overlay,
            fillOpacity: fillOpacity,
            scale: scale
        ))

        if let help {
            btn.help(help).accessibilityLabel(help)
        } else {
            btn
        }
    }
}

/// Hàng chọn được trong danh sách trên Tai thỏ (Độ phân giải, Danh sách ứng dụng Cleaner… — Cấp 5d).
struct NotchRowButtonStyle: ButtonStyle {
    var selected: Bool = false
    var tint: Color = NotchPalette.accent
    var cornerRadius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        NotchRowButtonBody(configuration: configuration, selected: selected, tint: tint, cornerRadius: cornerRadius)
    }
}

private struct NotchRowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let tint: Color
    let cornerRadius: CGFloat
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        let pressed = configuration.isPressed && enabled
        let isNeutral = tint == .white

        let fill: Color = {
            if selected {
                if isNeutral {
                    return Color.white.opacity(pressed ? 0.26 : (activeHover ? 0.22 : 0.16))
                }
                return tint.opacity(pressed ? 0.28 : (activeHover ? 0.24 : 0.18))
            }
            return Color.white.opacity(pressed ? 0.16 : (activeHover ? 0.11 : 0.05))
        }()

        let stroke: Color = {
            if selected {
                if isNeutral {
                    return Color.white.opacity(activeHover ? 0.45 : 0.32)
                }
                return tint.opacity(activeHover ? 0.58 : 0.42)
            }
            return Color.white.opacity(activeHover ? 0.16 : 0)
        }()

        return configuration.label
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(stroke, lineWidth: 1))
            .scaleEffect(pressed ? 0.985 : 1)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { inside in withAnimation(HoverAnim.micro) { hovered = inside } }
            .onDisappear { hovered = false }
    }
}

/// Menu cấp quyền Ghi màn hình dùng chung cho Capture & Display PiP trên Tai thỏ.
struct ScreenRecordingPermissionMenu: View {
    var title: String = L("Cấp quyền ghi màn hình", "Allow Screen Recording")
    var collapseNotch: Bool = true

    var body: some View {
        NotchPillMenu(
            title: title,
            symbol: "lock.open",
            compact: true,
            prominent: true,
            tint: NotchPalette.warning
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
    /// Thẻ Bảng lớn bo kiểu `.continuous`: viền rê chuột phải trùng đúng mép thẻ.
    var style: RoundedCornerStyle = .circular
    @State private var hovered = false
    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: style).strokeBorder(Color.white.opacity(hovered ? 0.28 : 0), lineWidth: 1))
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

// MARK: - Bảng lớn: bố cục rộng rãi (Dịch / Từ điển / Tiền tệ)

/// Bảng lớn đặt `true` cho các view dùng chung với tai thỏ (Dịch, Từ điển, Tiền tệ): view đó đổi sang bố cục rộng rãi,
/// giãn kín cửa sổ. Mặc định `false` = giữ nguyên bố cục gọn của tai thỏ.
private struct RoomyLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var roomyLayout: Bool {
        get { self[RoomyLayoutKey.self] }
        set { self[RoomyLayoutKey.self] = newValue }
    }
}

/// Số đo chung của bố cục rộng rãi: ba mục con của Dịch nhanh trên Bảng lớn dùng cùng nhịp khoảng cách, cùng ô nhập, cùng thẻ.
enum BigBoardMetrics {
    /// Nhịp khoảng cách giữa các khối (hàng mục con, ô nhập, thẻ, thanh nút).
    static let spacing: CGFloat = 12
    /// Chiều cao ô nhập một dòng (Từ điển, Tiền tệ).
    static let inputHeight: CGFloat = 36
    static let cardRadius: CGFloat = NotchTokens.cardCornerRadius
    /// Lề trong của thẻ chứa chữ.
    static let inset: CGFloat = 14
    /// Cỡ chữ nội dung đọc / gõ.
    static let bodySize: CGFloat = 15
    static let bodyLineSpacing: CGFloat = 4
    /// Nút icon tròn trong thẻ và trên đầu thẻ.
    static let iconButton: CGFloat = 28
    static let iconSymbol: CGFloat = 12
    /// Bề ngang tối đa của cột chữ dài cho dễ đọc.
    static let readableWidth: CGFloat = 680
}

/// Thẻ nền của bố cục rộng rãi: kính trắng nhạt (hoặc màu nhấn nhạt) + viền mảnh, bo `cardRadius`.
/// `hover: true` cho vùng gõ / đọc chữ: viền sáng khi rê chuột (`hoverOutline`), không phóng to để khỏi lệch bố cục.
struct BigBoardCard: ViewModifier {
    var tint: Color? = nil
    var hover = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: BigBoardMetrics.cardRadius, style: .continuous)
        let card = content
            .background(shape.fill(tint.map { $0.opacity(0.13) } ?? Color.white.opacity(0.055)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(tint.map { $0.opacity(0.30) } ?? Color.white.opacity(0.09), lineWidth: 1))
        if hover {
            card.modifier(HoverOutline(cornerRadius: BigBoardMetrics.cardRadius, style: .continuous))
        } else {
            card
        }
    }
}

/// Ô nhập một dòng của bố cục rộng rãi: viên kính cao `inputHeight`, nút phụ (xoá, Tra từ, chọn tiền) nằm gọn bên trong.
struct BigBoardField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity)
            .frame(height: BigBoardMetrics.inputHeight)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
            .hoverOutline(cornerRadius: BigBoardMetrics.inputHeight / 2)
    }
}

extension View {
    func bigBoardCard(tint: Color? = nil, hover: Bool = false) -> some View {
        modifier(BigBoardCard(tint: tint, hover: hover))
    }
    func bigBoardField() -> some View { modifier(BigBoardField()) }
}

/// Trạng thái trống / không tìm thấy dùng chung, đặt giữa thẻ: icon trong vòng tròn mờ, tiêu đề, dòng phụ, rồi phần thêm (chip, nút).
struct BigBoardEmptyState<Extra: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(spacing: BigBoardMetrics.spacing) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 48, height: 48)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(NotchPalette.textMuted)
                        .lineSpacing(2)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            extra()
                .padding(.top, 2)
        }
        .frame(maxWidth: 440)
        .padding(BigBoardMetrics.inset)
        .accessibilityElement(children: .contain)
    }
}

extension BigBoardEmptyState where Extra == EmptyView {
    init(symbol: String, title: String, subtitle: String? = nil) {
        self.init(symbol: symbol, title: title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - Bề mặt Cửa sổ macOS chuẩn (Cài đặt, Editor, Popover)

/// Nút chữ chuẩn trong cửa sổ Cài đặt, trình sửa ảnh & hộp thoại.
struct AdaptiveButtonStyle: ButtonStyle {
    let prominent: Bool
    var fullWidth: Bool = false
    var destructive: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        AdaptiveButtonBody(configuration: configuration, prominent: prominent, fullWidth: fullWidth, destructive: destructive)
    }
}

private struct AdaptiveButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let fullWidth: Bool
    let destructive: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        let fg: Color = {
            if prominent { return .white }
            if destructive { return Color.red }
            return Color.primary
        }()
        let bg: Color = {
            if prominent {
                let base = destructive ? Color.red : Color.accentColor
                return base.opacity(configuration.isPressed ? 0.78 : (activeHover ? 0.88 : 1.0))
            }
            if destructive {
                return Color.red.opacity(configuration.isPressed ? 0.22 : (activeHover ? 0.15 : 0.09))
            }
            return Color.primary.opacity(configuration.isPressed ? 0.18 : (activeHover ? 0.13 : 0.08))
        }()
        let stroke: Color = {
            if destructive && !prominent {
                return Color.red.opacity(activeHover ? 0.45 : 0.25)
            }
            return Color.primary.opacity(activeHover ? 0.24 : 0.14)
        }()

        labelView
            .foregroundStyle(fg)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(bg)
            }
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(stroke, lineWidth: 1)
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
    let destructive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        content.buttonStyle(AdaptiveButtonStyle(prominent: prominent, fullWidth: fullWidth, destructive: destructive))
    }
}

extension View {
    func glassButton(prominent: Bool = false, fullWidth: Bool = false, destructive: Bool = false) -> some View {
        modifier(GlassButton(prominent: prominent, fullWidth: fullWidth, destructive: destructive))
    }
}

/// Chip chọn / bộ lọc chuẩn trong cửa sổ macOS (Cài đặt, Popover, Editor — phản hồi mượt, không phóng nảy).
struct WindowChipStyle: ButtonStyle {
    let selected: Bool
    var tint: Color = .accentColor
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        WindowChipBody(configuration: configuration, selected: selected, tint: tint, compact: compact)
    }
}

private struct WindowChipBody: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let tint: Color
    let compact: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let activeHover = hovered && enabled
        let pressed = configuration.isPressed && enabled

        let fill: Color = {
            if selected {
                return tint.opacity(pressed ? 0.30 : (activeHover ? 0.25 : 0.18))
            }
            return Color.primary.opacity(pressed ? 0.17 : (activeHover ? 0.12 : 0.07))
        }()

        let stroke: Color = {
            if selected {
                return tint.opacity(activeHover ? 0.60 : 0.45)
            }
            return Color.primary.opacity(activeHover ? 0.20 : 0.10)
        }()

        let fg: Color = selected ? tint : Color.primary.opacity(activeHover ? 1.0 : 0.85)

        return configuration.label
            .font(.system(size: compact ? 11 : 12, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 4 : 5)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
            .foregroundStyle(fg)
            .scaleEffect(pressed ? 0.96 : 1)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule())
            .onHover { inside in withAnimation(HoverAnim.window) { hovered = inside } }
            .onDisappear { hovered = false }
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
