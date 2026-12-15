// Super Notch — Tab 8: Màn hình (Điều khiển hiển thị BetterDisplay: Brightness/DDC, Extra Dim, Warm Tint, Night Shift, True Tone, HiDPI/Hz/Rotation/Mirror, Virtual Display & PiP).

import AppKit
import CoreGraphics
import SwiftUI

/// Hàng nổi bật của Màn hình: 3 mục con, tên màn hình đang chỉnh (tối đa 12 ký tự; hết chỗ thì bỏ độ phân giải) và nút quét lại.
struct DisplayHeaderAccessory: View {
    @ObservedObject private var dm = DisplayManager.shared
    @AppStorage("displayHubSubTab") private var subTabRaw = DisplayHubSubTab.brightness.rawValue

    private var subTab: DisplayHubSubTab {
        DisplayHubSubTab(rawValue: subTabRaw) ?? .brightness
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showResolution: true)
            row(showResolution: false)
        }
    }

    private func compactName(_ s: String, maxChars: Int) -> String {
        guard s.count > maxChars else { return s }
        return String(s.prefix(max(4, maxChars - 1))) + "…"
    }

    /// Tên ngắn trên hàng đầu: màn hình của chính máy Mac gọi gọn là "Màn hình Mac" thay vì cắt cụt "Built-in Re…".
    private func shortName(_ d: ManagedDisplay) -> String {
        d.isBuiltin && !d.isVirtual ? L("Màn hình Mac", "Built-in") : compactName(d.name, maxChars: 12)
    }

    private func row(showResolution: Bool) -> some View {
        let tint = Tab.display.tint
        let subTabBinding = Binding<DisplayHubSubTab>(
            get: { subTab },
            set: { subTabRaw = $0.rawValue }
        )
        return HStack(spacing: 6) {
            NotchSubTabBar(items: DisplayHubSubTab.allCases, selection: subTabBinding, tint: tint)

            Spacer(minLength: 4)

            if let cur = dm.selectedDisplay {
                if dm.displays.count > 1 {
                    NotchPillMenu(
                        title: shortName(cur),
                        symbol: cur.isVirtual ? "rectangle.dashed.badge.record" : (cur.isBuiltin ? "laptopcomputer" : "display"),
                        compact: true,
                        prominent: false
                    ) {
                        ForEach(dm.displays) { d in
                            Button {
                                dm.selectedDisplayID = d.id
                            } label: {
                                HStack {
                                    Text("\(d.name) (\(d.shortResolution))")
                                    if d.id == cur.id { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                    .help(L("Chọn màn hình muốn điều chỉnh", "Select display to control"))
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: cur.isBuiltin ? "laptopcomputer" : "display")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(tint)
                        Text(shortName(cur))
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                        if showResolution {
                            Text(cur.shortResolution)
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                    }
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                }
            }

            NotchMiniIconButton(
                symbol: "arrow.clockwise",
                size: 24,
                iconSize: 10.5,
                fillOpacity: 0.08,
                help: L("Quét lại màn hình và khả năng chỉnh độ sáng", "Rescan displays and brightness control")
            ) {
                dm.refreshDisplays(probeDDC: true)
            }
        }
    }
}

struct DisplayHubView: View {
    @ObservedObject private var dm = DisplayManager.shared
    @ObservedObject private var settings = DisplaySettings.shared
    @ObservedObject private var vdisp = VirtualDisplayManager.shared
    @ObservedObject private var pip = DisplayPiPManager.shared
    @ObservedObject private var perms = PermissionCenter.shared
    @ObservedObject private var hidpi = HiDPIOverrideManager.shared
    @AppStorage("displayHubSubTab") private var subTabRaw = DisplayHubSubTab.brightness.rawValue

    private var subTab: DisplayHubSubTab {
        DisplayHubSubTab(rawValue: subTabRaw) ?? .brightness
    }

    private var currentDisplay: ManagedDisplay? {
        dm.selectedDisplay
    }

    var body: some View {
        VStack(spacing: 7) {
            Group {
                switch subTab {
                case .brightness: brightnessColorContent
                case .resolution: resolutionContent
                case .virtualPiP: virtualPiPContent
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            if let msg = dm.statusMessage {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 10))
                    Text(msg)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Tab.display.tint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
        }
        .onAppear {
            dm.refreshDisplays(probeDDC: false)
        }
    }

    // MARK: - Sub-tab 1: Độ sáng & Màu sắc

    @ViewBuilder
    private var brightnessColorContent: some View {
        if let d = currentDisplay {
            HStack(spacing: 8) {
                brightnessHardwareCard(d)
                    .frame(width: 326)
                colorProtectionCard(d)
                    .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            emptyDisplayCard
        }
    }

    private func brightnessHardwareCard(_ d: ManagedDisplay) -> some View {
        let minBright: Double = d.brightnessMethod == .native ? 0.05 : 0.0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                Text(L("Độ sáng", "Brightness"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(d.brightnessMethod.badgeText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                    .foregroundStyle(Color.white.opacity(0.85))
                Spacer(minLength: 4)
                Text("\(Int((d.brightness * 100).rounded()))%")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textPrimary)
            }

            Slider(value: Binding(
                get: { d.brightness },
                set: { dm.setBrightness($0, for: d.id) }
            ), in: minBright...1.0)
            .tint(NotchPalette.accent)
            .controlSize(.small)

            Divider().overlay(Color.white.opacity(0.08))

            if d.supportsDDC {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchPalette.textPrimary)
                    Text(L("Loa", "Vol"))
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                    Slider(value: Binding(
                        get: { d.volume },
                        set: { dm.setVolume($0, for: d.id) }
                    ), in: 0.0...1.0)
                    .tint(NotchPalette.accent)
                    .controlSize(.small)
                    Text("\(Int((d.volume * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 34, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    Text(L("Tương phản", "Contrast"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .fixedSize()
                    Slider(value: Binding(
                        get: { d.contrast },
                        set: { dm.setContrast($0, for: d.id) }
                    ), in: 0.0...1.0)
                    .tint(NotchPalette.accent)
                    .controlSize(.small)
                    NotchPillMenu(title: L("Ngõ vào", "Input"), symbol: "cable.connector", compact: true) {
                        ForEach(DDCInputSource.allCases) { src in
                            Button(src.title) { dm.setInputSource(src, for: d.id) }
                        }
                    }
                    .help(L("Chuyển cổng HDMI / DisplayPort / USB-C trên màn hình rời", "Switch external monitor input source"))
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchPalette.textPrimary)
                    Text(L("Giảm sáng sâu", "Extra Dim"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: 4)
                    Text("\(Int((d.extraDim * 100).rounded()))%")
                        .font(.system(size: 11, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(d.extraDim > 0.01 ? NotchPalette.textPrimary : .white.opacity(0.5))
                    if d.extraDim > 0.01 {
                        Button(L("Tắt", "Off")) { dm.setExtraDim(0, for: d.id) }
                            .buttonStyle(PillButton(compact: true))
                    }
                }

                Slider(value: Binding(
                    get: { d.extraDim },
                    set: { dm.setExtraDim($0, for: d.id) }
                ), in: 0.0...settings.maxExtraDim)
                .tint(NotchPalette.accent)
                .controlSize(.small)

                Text(d.isBuiltin
                     ? L("Giảm thấp hơn mức tối thiểu của hệ thống vào ban đêm", "Dim further below macOS minimum brightness at night")
                     : L("Điều chỉnh qua lớp phủ phần mềm không làm tối ảnh chụp", "Software brightness overlay excluded from captures"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .hoverCard()
    }

    private func colorProtectionCard(_ d: ManagedDisplay) -> some View {
        let hasOverlay = d.extraDim > 0.01 || d.tintPreset != .none
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sun.haze.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                Text(L("Màu sắc & Bảo vệ mắt", "Color & Eye Care"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if hasOverlay {
                    Button(L("Đặt lại", "Reset")) {
                        dm.resetDimAndTint(for: d.id)
                    }
                    .buttonStyle(PillButton(compact: true))
                }
            }

            HStack(spacing: 5) {
                if dm.nightShiftSupported {
                    displayChip(
                        symbol: "moon.stars.fill",
                        label: "Night Shift",
                        active: dm.nightShiftEnabled,
                        tint: NotchPalette.accent
                    ) {
                        dm.toggleNightShift()
                    }
                }
                if dm.trueToneSupported {
                    displayChip(
                        symbol: "aqi.medium",
                        label: "True Tone",
                        active: dm.trueToneEnabled,
                        tint: NotchPalette.accent
                    ) {
                        dm.toggleTrueTone()
                    }
                }
                if d.supportsDDC {
                    displayChip(
                        symbol: "moon.fill",
                        label: L("Giảm sáng", "Extra Dim"),
                        active: d.extraDim > 0.01,
                        tint: NotchPalette.accent
                    ) {
                        dm.setExtraDim(d.extraDim > 0.01 ? 0 : 0.35, for: d.id)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                ForEach(DisplayTintPreset.allCases) { preset in
                    let active = d.tintPreset == preset
                    Button {
                        dm.setTintPreset(preset, for: d.id)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(preset.swatchColor)
                                .frame(width: 7, height: 7)
                            Text(preset.title)
                        }
                    }
                    .buttonStyle(NotchChipStyle(selected: active, tint: NotchPalette.accent, size: .micro))
                }
                Spacer(minLength: 0)
            }

            if d.tintPreset != .none {
                HStack(spacing: 6) {
                    Text(L("Độ ấm:", "Tint:"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .fixedSize()
                    Slider(value: Binding(
                        get: { d.tintStrength },
                        set: { dm.setTintStrength($0, for: d.id) }
                    ), in: 0.1...1.0)
                    .tint(NotchPalette.accent)
                    .controlSize(.small)
                    Text("\(Int((d.tintStrength * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textPrimary)
                        .frame(width: 34, alignment: .trailing)
                }
            } else if d.supportsDDC && d.extraDim > 0.01 {
                HStack(spacing: 6) {
                    Text(L("Giảm sáng:", "Dim:"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .fixedSize()
                    Slider(value: Binding(
                        get: { d.extraDim },
                        set: { dm.setExtraDim($0, for: d.id) }
                    ), in: 0.0...settings.maxExtraDim)
                    .tint(NotchPalette.accent)
                    .controlSize(.small)
                    Text("\(Int((d.extraDim * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textPrimary)
                        .frame(width: 34, alignment: .trailing)
                }
            } else if dm.nightShiftEnabled {
                HStack(spacing: 6) {
                    Text("Night Shift:")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .fixedSize()
                    Slider(value: Binding(
                        get: { dm.nightShiftStrength },
                        set: { dm.setNightShiftStrength($0) }
                    ), in: 0.0...1.0)
                    .tint(NotchPalette.accent)
                    .controlSize(.small)
                    Text("\(Int((dm.nightShiftStrength * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(NotchPalette.textPrimary)
                        .frame(width: 34, alignment: .trailing)
                }
            } else {
                Text(L("Không làm tối ảnh chụp & video quay màn hình", "Excluded from screenshots & screen recordings"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .hoverCard()
    }

    // MARK: - Sub-tab 2: Độ phân giải HiDPI, Tần số quét, Xoay & Phản chiếu

    @ViewBuilder
    private var resolutionContent: some View {
        if let d = currentDisplay {
            let editorID = hidpi.editorDisplayID
            HStack(spacing: 8) {
                resolutionListCard(d)
                    .frame(width: 326)
                refreshRotationMirrorCard(d)
                    .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            // Trình thêm HiDPI phủ đúng khung hai thẻ nên tai thỏ giữ nguyên chiều cao.
            .opacity(editorID == nil ? 1 : 0)
            .allowsHitTesting(editorID == nil)
            .accessibilityHidden(editorID != nil)
            .overlay {
                if let editorID {
                    HiDPIOverrideEditor(displayID: editorID)
                        .transition(.opacity)
                }
            }
            .onChange(of: dm.selectedDisplayID) { _, newID in
                hidpi.followSelection(newID)
            }
        } else {
            emptyDisplayCard
        }
    }

    private func resolutionListCard(_ d: ManagedDisplay) -> some View {
        let filteredModes = settings.preferHiDPIOnly
            ? d.modes.filter(\.isHiDPI)
            : d.modes
        let shownModes = filteredModes.isEmpty ? d.modes : filteredModes
        let addedByOverride = hidpi.addedSizes(forDisplayID: d.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("Độ phân giải", "Resolutions"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !d.isVirtual {
                    let unlocked = !addedByOverride.isEmpty
                    displayChip(
                        symbol: unlocked ? "lock.open.fill" : "lock.open",
                        label: unlocked ? L("HiDPI+", "HiDPI+") : L("Mở khoá HiDPI", "Unlock HiDPI"),
                        active: unlocked,
                        tint: Tab.display.tint
                    ) {
                        withAnimation(HoverAnim.layout) {
                            hidpi.openEditor(for: d.id)
                        }
                    }
                }
                displayChip(
                    symbol: "sparkles",
                    label: settings.preferHiDPIOnly ? "HiDPI" : L("Tất cả", "All"),
                    active: settings.preferHiDPIOnly,
                    tint: Tab.display.tint
                ) {
                    settings.preferHiDPIOnly.toggle()
                }
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 4) {
                    ForEach(shownModes) { opt in
                        Button {
                            dm.applyResolution(option: opt, for: d.id)
                        } label: {
                            HStack(spacing: 6) {
                                Text("\(opt.logicalWidth) × \(opt.logicalHeight)")
                                    .font(.system(size: 11, weight: opt.isCurrent ? .bold : .medium))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                if opt.isHiDPI {
                                    Text("HiDPI")
                                        .font(.system(size: 9, weight: .semibold))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Color.white.opacity(0.14)))
                                        .foregroundStyle(.white.opacity(0.85))
                                    if addedByOverride.contains(HiDPISize(width: opt.logicalWidth, height: opt.logicalHeight)) {
                                        HiDPIAddedBadge()
                                    }
                                }
                                Spacer(minLength: 4)
                                Text("\(opt.pixelWidth)×\(opt.pixelHeight)")
                                    .font(.system(size: 9.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.45))
                                if opt.isCurrent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Tab.display.tint)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(NotchRowButtonStyle(selected: opt.isCurrent, tint: Tab.display.tint, cornerRadius: 7))
                    }
                }
            }
            .frame(height: 118)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    private func refreshRotationMirrorCard(_ d: ManagedDisplay) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            refreshRateSection(d)
            Divider().overlay(Color.white.opacity(0.08))
            rotationSection(d)
            Divider().overlay(Color.white.opacity(0.08))
            mirrorSection(d)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .hoverCard(tint: Tab.display.tint)
    }

    private func refreshRateSection(_ d: ManagedDisplay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Tần số quét", "Refresh Rate"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
            if d.currentRefreshRates.isEmpty {
                Text(d.refreshHz > 0 ? "\(d.refreshHz) Hz" : L("Cố định", "Fixed"))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
            } else {
                HStack(spacing: 4) {
                    ForEach(d.currentRefreshRates.prefix(4), id: \.self) { hz in
                        refreshRateChip(hz: hz, active: d.refreshHz == hz, displayID: d.id)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func refreshRateChip(hz: Int, active: Bool, displayID: CGDirectDisplayID) -> some View {
        Button {
            dm.applyRefreshRate(hz, for: displayID)
        } label: {
            Text("\(hz)Hz")
        }
        .buttonStyle(NotchChipStyle(selected: active, tint: NotchPalette.accent, size: .micro))
    }

    private func rotationSection(_ d: ManagedDisplay) -> some View {
        let angles = [0, 90, 180, 270]
        return HStack(spacing: 6) {
            Text(L("Xoay", "Rotate"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 2)
            ForEach(angles, id: \.self) { deg in
                rotationChip(deg: deg, active: d.rotation == deg, canRotate: d.canRotate, displayID: d.id)
            }
        }
    }

    private func rotationChip(deg: Int, active: Bool, canRotate: Bool, displayID: CGDirectDisplayID) -> some View {
        Button {
            dm.setRotation(deg, for: displayID)
        } label: {
            Text("\(deg)°")
        }
        .buttonStyle(NotchChipStyle(selected: active, tint: NotchPalette.accent, size: .micro))
        .disabled(!canRotate)
    }

    @ViewBuilder
    private func mirrorSection(_ d: ManagedDisplay) -> some View {
        let others = dm.displays.filter { $0.id != d.id }
        HStack(spacing: 6) {
            Text(L("Phản chiếu", "Mirror"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            if others.isEmpty {
                Button(L("Tạo màn hình ảo", "Add Virtual")) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        subTabRaw = DisplayHubSubTab.virtualPiP.rawValue
                    }
                }
                .buttonStyle(PillButton(compact: true))
            } else {
                let masterName = others.first(where: { $0.id == d.mirrorMasterID })?.name
                NotchPillMenu(
                    title: masterName.map { compactName($0, maxChars: 16) } ?? L("Mở rộng", "Extended"),
                    compact: true
                ) {
                    Button {
                        dm.setMirroring(displayID: d.id, masterID: nil)
                    } label: {
                        HStack {
                            Text(L("Màn hình mở rộng (Extended)", "Extended Display"))
                            if !d.isMirrored { Image(systemName: "checkmark") }
                        }
                    }
                    Divider()
                    ForEach(others) { mDisp in
                        Button {
                            dm.setMirroring(displayID: d.id, masterID: mDisp.id)
                        } label: {
                            HStack {
                                Text(L("Phản chiếu theo \(mDisp.name)", "Mirror \(mDisp.name)"))
                                if d.mirrorMasterID == mDisp.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sub-tab 3: Màn hình ảo & PiP

    private var virtualPiPContent: some View {
        HStack(spacing: 8) {
            virtualDisplayCard
                .frame(width: 326)
            pipDisplaysCard
                .frame(maxWidth: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var virtualDisplayCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("Màn hình ảo", "Virtual Displays"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                NotchPillMenu(title: settings.lastVirtualPreset.shortTitle, compact: true) {
                    ForEach(VirtualDisplayPreset.allCases) { p in
                        Button {
                            settings.lastVirtualPreset = p
                        } label: {
                            HStack {
                                Text(p.title)
                                if settings.lastVirtualPreset == p { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                Button(L("Tạo", "Add")) {
                    _ = dm.createVirtualDisplay(preset: settings.lastVirtualPreset)
                }
                .buttonStyle(PillButton(prominent: true, compact: true))
                .disabled(!vdisp.isSupported)
            }

            if vdisp.virtualDisplays.isEmpty {
                Spacer(minLength: 2)
                Text(vdisp.isSupported
                     ? L("Tạo màn hình ảo HiDPI tách biệt để trình chiếu, chia sẻ hoặc xem qua cửa sổ PiP.",
                         "Create an isolated HiDPI virtual display for screen sharing, presentations or PiP.")
                     : L("Thiết bị này không hỗ trợ CGVirtualDisplay.", "CGVirtualDisplay is unavailable on this Mac."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 5) {
                        ForEach(vdisp.virtualDisplays) { vd in
                            let pipActive = pip.activeDisplayIDs.contains(vd.displayID)
                            HStack(spacing: 6) {
                                Image(systemName: "rectangle.dashed.badge.record")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(NotchPalette.textPrimary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(vd.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                    Text(vd.preset.title)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.white.opacity(0.5))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button(pipActive ? L("Đóng PiP", "Hide PiP") : "PiP") {
                                    pip.togglePiP(for: vd.displayID, name: vd.name)
                                }
                                .buttonStyle(PillButton(prominent: pipActive, compact: true))
                                Button {
                                    dm.destroyVirtualDisplay(displayID: vd.displayID)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .frame(width: 22, height: 22)
                                        .background(Circle().fill(Color.white.opacity(0.1)))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(HoverPlain(scale: 1.06))
                                .help(L("Xoá màn hình ảo", "Remove virtual display"))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                        }
                    }
                }
                .frame(height: 108)
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    private var pipDisplaysCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("Cửa sổ PiP màn hình", "Display PiP Window"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !perms.screenRecordingGranted {
                    ScreenRecordingPermissionMenu(title: L("Cấp quyền ghi màn hình", "Allow Screen Recording"))
                }
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 5) {
                    ForEach(dm.displays) { d in
                        let active = pip.activeDisplayIDs.contains(d.id)
                        HStack(spacing: 6) {
                            Image(systemName: d.isVirtual ? "rectangle.dashed" : (d.isBuiltin ? "laptopcomputer" : "display"))
                                .font(.system(size: 11))
                                .foregroundStyle(active ? NotchPalette.positive : .white.opacity(0.65))
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(d.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Text(d.shortResolution)
                                    .font(.system(size: 9.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.5))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button(active ? L("Đóng", "Close") : L("Mở PiP", "Open PiP")) {
                                pip.togglePiP(for: d.id, name: d.name)
                            }
                            .buttonStyle(PillButton(prominent: active, compact: true))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
                    }
                }
            }
            .frame(height: 108)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    // MARK: - Helpers

    private var emptyDisplayCard: some View {
        VStack(spacing: 6) {
            Image(systemName: Tab.display.symbol).font(.system(size: 20)).foregroundStyle(Tab.display.tint)
            Text(L("Chưa phát hiện màn hình", "No displays detected")).font(.system(size: 12, weight: .semibold))
        }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    private func displayChip(symbol: String, label: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(label)
            }
        }
        .buttonStyle(NotchChipStyle(selected: active, tint: tint, size: .micro))
    }

    private func compactName(_ s: String, maxChars: Int) -> String {
        guard s.count > maxChars else { return s }
        return String(s.prefix(max(4, maxChars - 1))) + "…"
    }
}
