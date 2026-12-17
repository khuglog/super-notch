// Super Notch — Cài đặt → Chức năng: lưới thẻ bật / tắt 11 khối, nhóm tính năng chạy nền,
// dải "Chức năng này đang tắt" ở đầu trang riêng của khối và nhãn "Đang tắt" trong kết quả tìm kiếm.
// Mọi thay đổi khối đều đi qua `FeatureCenter.shared.set(_:enabled:)`; dịch vụ tự start()/stop() theo đó.

import SwiftUI

// MARK: - Lưới thẻ khối chức năng

/// Lưới 2 cột, mỗi khối một thẻ. Thứ tự theo `Feature.allCases` (Nhạc đầu tiên, như tai thỏ).
struct FeatureToggleGrid: View {
    @ObservedObject private var center = FeatureCenter.shared

    private let columns = [GridItem(.flexible(), spacing: 10, alignment: .top), GridItem(.flexible(), spacing: 10, alignment: .top)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(Feature.allCases) { f in
                let on = center.isEnabled(f)
                FeatureToggleCard(
                    feature: f,
                    on: on,
                    // Khối cố định cuối cùng còn bật thì khoá công tắc (luôn phải còn ít nhất một mục trên tai thỏ).
                    locked: on && !FeatureRules.canDisable(f, enabled: center.enabled),
                    set: { value in withAnimation(HoverAnim.micro) { center.set(f, enabled: value) } }
                )
            }
        }
    }
}

/// Thẻ một khối: ô icon màu nhấn, tên, mô tả, việc chạy ngầm và công tắc. Bấm cả thẻ cũng bật / tắt.
struct FeatureToggleCard: View {
    let feature: Feature
    let on: Bool
    let locked: Bool
    let set: (Bool) -> Void

    private static let lockedHelp = L("Cần giữ ít nhất một chức năng", "Keep at least one feature on")

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                set(!on)
            } label: {
                HStack(alignment: .top, spacing: 11) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(on ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.07))
                        .frame(width: 34, height: 34)
                        .overlay {
                            Image(systemName: feature.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(on ? Color.accentColor : Color.secondary)
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(feature.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            // Chừa chỗ cho công tắc nằm đè ở góc phải trên.
                            .padding(.trailing, 40)
                            .frame(minHeight: 18, alignment: .leading)
                        Text(feature.blurb)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 9, weight: .semibold))
                            Text(feature.backgroundNote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .softCard(cornerRadius: 12)
                .opacity(on ? 1 : 0.55)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(WindowRowButtonStyle(cornerRadius: 12))
            .disabled(locked)
            .accessibilityLabel(feature.title)
            .accessibilityValue(on ? L("Đang bật", "On") : L("Đang tắt", "Off"))

            Toggle(feature.title, isOn: Binding(get: { on }, set: { set($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(locked)
                .padding(.top, 11)
                .padding(.trailing, 12)
        }
        .frame(maxHeight: .infinity)
        .help(locked ? Self.lockedHelp : "")
        .animation(HoverAnim.micro, value: on)
    }
}

// MARK: - Tính năng chạy nền

/// Năm công tắc không thuộc khối nào trên tai thỏ. Ghi thẳng vào khoá UserDefaults / setter sẵn có,
/// FeatureLifecycle và các bộ điều khiển tự phản ứng theo.
struct BackgroundFeaturesCard: View {
    @AppStorage("handoffEnabled") private var handoffEnabled = true
    @AppStorage("showRecording") private var showRecording = true
    @AppStorage("showNetwork") private var showNetwork = true
    @ObservedObject private var smoothScroll = SmoothScrollSettings.shared
    @ObservedObject private var menuBarHider = MenuBarHiderController.shared

    var body: some View {
        VStack(spacing: 0) {
            row(symbol: "laptopcomputer.and.iphone",
                title: L("Handoff", "Handoff"),
                subtitle: L("Bản sao chép và thông báo từ iPhone / iPad", "Copies and alerts from your iPhone / iPad"),
                note: L("Báo chép từ iPhone vẫn kiểm tra bộ nhớ tạm (rất nhẹ) kể cả khi Bộ nhớ tạm tắt.",
                        "iPhone copy alerts keep a light clipboard check running, even with Clipboard off."),
                isOn: $handoffEnabled)
            Divider().padding(.leading, 50)
            row(symbol: "waveform",
                title: L("Chấm ghi âm", "Recording dot"),
                subtitle: L("Hiện sóng âm bên tai thỏ khi có app dùng micro", "Shows a waveform beside the notch while an app uses the mic"),
                isOn: $showRecording)
            Divider().padding(.leading, 50)
            row(symbol: "wifi.exclamationmark",
                title: L("Báo mất mạng", "Internet alerts"),
                subtitle: L("Báo trên tai thỏ khi mất mạng hoặc có mạng lại", "Tells you on the notch when the internet drops or returns"),
                isOn: $showNetwork)
            Divider().padding(.leading, 50)
            row(symbol: "computermouse",
                title: L("Cuộn mượt", "Smooth scrolling"),
                subtitle: L("Chuột rời có con lăn cuộn êm như trackpad", "Mouse wheels scroll as smoothly as a trackpad"),
                isOn: $smoothScroll.enabled)
            Divider().padding(.leading, 50)
            row(symbol: "menubar.rectangle",
                title: L("Thu gọn Thanh Menu", "Collapse the menu bar"),
                subtitle: L("Ẩn bớt icon trên Thanh Menu sau một vạch ngăn", "Hides some menu bar icons behind a separator"),
                isOn: $menuBarHider.enabled)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(cornerRadius: 14)
    }

    private func row(symbol: String, title: String, subtitle: String, note: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn.wrappedValue ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(note)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 1)
                }
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 9)
        .animation(HoverAnim.micro, value: isOn.wrappedValue)
    }
}

// MARK: - Khối đang tắt

/// Dải đầu trang Cài đặt riêng của một khối đang tắt. Dùng chung cho mọi trang có khối (xem `SettingsSection.feature`).
struct FeatureOffBanner: View {
    let feature: Feature

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.circle")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NotchPalette.warning)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(NotchPalette.warning.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Chức năng này đang tắt", "This feature is off"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(L("\(feature.title) không hiện trên tai thỏ và không chạy ngầm. Cài đặt bên dưới vẫn được giữ.",
                       "\(feature.title) is hidden from the notch and does nothing in the background. Your settings below are kept."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(L("Bật", "Turn on")) {
                withAnimation(HoverAnim.micro) { FeatureCenter.shared.set(feature, enabled: true) }
            }
            .glassButton(prominent: true)
            .layoutPriority(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(NotchPalette.warning.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(NotchPalette.warning.opacity(0.28), lineWidth: 1))
    }
}

/// Nhãn tĩnh "Đang tắt" cạnh kết quả tìm kiếm của khối đang tắt (không bấm được; nút Bật nằm ngay sau).
struct FeatureOffTag: View {
    var body: some View {
        Text(L("Đang tắt", "Off"))
            .font(.system(size: 10.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
    }
}

/// "Đang bật 9/11" ở góc phải tiêu đề trang Chức năng.
struct FeatureCountBadge: View {
    let on: Int
    let total: Int

    var body: some View {
        Text(L("Đang bật \(on)/\(total)", "\(on)/\(total) on"))
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .contentTransition(.numericText())
            .animation(HoverAnim.micro, value: on)
    }
}
