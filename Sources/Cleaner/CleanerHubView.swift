// Super Notch — Tab 10: Dọn dẹp (Rác hệ thống, Gỡ app sạch file thừa, File lớn/cũ, Khởi động & Lau bàn phím).

import AppKit
import SwiftUI

struct CleanerHubView: View {
    @ObservedObject private var cleaner = CleanerManager.shared
    @ObservedObject private var settings = CleanerSettings.shared
    @ObservedObject private var perms = PermissionCenter.shared

    @AppStorage("cleanerHubSubTab") private var subTabRaw = CleanerSubTab.junk.rawValue
    @State private var oldFilesOnly = false

    private var subTab: CleanerSubTab {
        CleanerSubTab(rawValue: subTabRaw) ?? .junk
    }

    var body: some View {
        VStack(spacing: 7) {
            subTabBar
            Group {
                switch subTab {
                case .junk: junkContent
                case .apps: appsContent
                case .largeFiles: largeFilesContent
                case .startup: startupContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            cleaner.scanAllIfNeeded()
        }
    }

    // MARK: - Sub-Tab Bar

    private var subTabBar: some View {
        let tint = Tab.cleaner.tint
        let subTabBinding = Binding<CleanerSubTab>(
            get: { subTab },
            set: { subTabRaw = $0.rawValue }
        )
        return HStack(spacing: 5) {
            NotchSubTabBar(items: CleanerSubTab.allCases, selection: subTabBinding, tint: tint)

            Spacer(minLength: 4)

            if let disk = cleaner.disk {
                HStack(spacing: 4) {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(L("Trống \(CleanerFormat.bytes(disk.availableBytes))",
                           "\(CleanerFormat.bytes(disk.availableBytes)) free"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.06)))
            }

            Button(L("Chi tiết", "Inspect")) {
                AppDelegate.shared?.controller.collapse(restoreFocus: false)
                CleanerDetailWindow.shared.show(tab: subTab)
            }
            .buttonStyle(PillButton(compact: true))
            .help(L("Mở cửa sổ chi tiết Dọn dẹp & Gỡ ứng dụng", "Open Cleaner & Uninstaller window"))

            NotchMiniIconButton(
                symbol: "arrow.clockwise",
                size: 24,
                iconSize: 10.5,
                fillOpacity: 0.08,
                scale: 1.05,
                help: L("Quét lại tất cả mục", "Rescan all sections")
            ) {
                cleaner.scanAll()
            }
        }
    }

    // MARK: - 1. Rác hệ thống

    private var junkContent: some View {
        HStack(spacing: 8) {
            junkSummaryCard
                .frame(width: 228)
            junkCategoriesCard
                .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private var junkSummaryCard: some View {
        let tint = Tab.cleaner.tint
        let selectedBytes = cleaner.selectedJunkBytes
        return VStack(alignment: .leading, spacing: 7) {
            // Thanh dung lượng đĩa
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(CleanerFormat.bootVolumeName)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let disk = cleaner.disk {
                        Text("\(CleanerFormat.bytes(disk.usedBytes)) / \(CleanerFormat.bytes(disk.totalBytes))")
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3.5).fill(Color.white.opacity(0.12))
                        let frac = cleaner.disk?.usedFraction ?? 0
                        RoundedRectangle(cornerRadius: 3.5)
                            .fill(frac > 0.88 ? Color.orange : tint)
                            .frame(width: max(4, geo.size.width * frac))
                    }
                }
                .frame(height: 6)
            }

            Divider().overlay(Color.white.opacity(0.08))

            VStack(alignment: .leading, spacing: 2) {
                Text(cleaner.isScanningJunk
                     ? L("Đang quét rác…", "Scanning junk…")
                     : L("Có thể dọn sạch", "Ready to Clean"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Text(CleanerFormat.bytes(selectedBytes))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selectedBytes > 0 ? tint : .white.opacity(0.5))
                    .lineLimit(1)
                if let msg = cleaner.statusMessage {
                    Text(msg)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.cyan)
                        .lineLimit(1)
                } else {
                    Text(settings.moveToTrashByDefault
                         ? L("Chuyển an toàn vào Thùng rác", "Moves safely into Trash")
                         : L("Xoá trực tiếp (có hỏi lại)", "Direct delete (with confirm)"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button(L("Quét", "Scan")) {
                    cleaner.scanJunk()
                }
                .buttonStyle(PillButton(compact: true))
                .disabled(cleaner.isScanningJunk)

                Button(cleaner.isCleaningJunk ? L("Đang dọn", "Cleaning") : L("Dọn ngay", "Clean")) {
                    cleaner.cleanSelectedJunk()
                }
                .buttonStyle(PillButton(prominent: true, tint: tint, compact: true))
                .disabled(cleaner.isCleaningJunk || selectedBytes == 0)

                Spacer(minLength: 2)

                Button {
                    cleaner.openTrash()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                        .contentShape(Circle())
                }
                .buttonStyle(HoverPlain(scale: 1.05))
                .help(L("Mở Thùng rác", "Open Trash"))
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .hoverCard(tint: tint)
    }

    private var junkCategoriesCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(L("Danh mục rác", "Junk Categories"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if cleaner.isScanningJunk {
                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                } else {
                    Text(L("Tổng: \(CleanerFormat.bytes(cleaner.totalReclaimableBytes))",
                           "Total: \(CleanerFormat.bytes(cleaner.totalReclaimableBytes))"))
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize()
                }
            }

            if cleaner.junkGroups.isEmpty {
                Spacer()
                Text(cleaner.isScanningJunk
                     ? L("Đang quét bộ nhớ đệm và nhật ký…", "Scanning caches and logs…")
                     : L("Bấm Quét để kiểm tra rác hệ thống.", "Click Scan to check system junk."))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 4) {
                        ForEach(cleaner.junkGroups) { group in
                            junkCategoryRow(group)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    private func junkCategoryRow(_ group: JunkScanGroup) -> some View {
        HStack(spacing: 7) {
            Button {
                cleaner.setJunkCategory(group.category, selected: !group.isSelected)
            } label: {
                Image(systemName: group.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(group.isSelected ? group.category.tint : .white.opacity(0.38))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HoverPlain(scale: 1.05))
            .help(group.isSelected ? L("Bỏ chọn mục này", "Deselect category") : L("Chọn mục này để dọn", "Select category to clean"))

            Image(systemName: group.category.symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(group.category.tint)
                .frame(width: 14)

            Text(group.category.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)

            Spacer(minLength: 4)

            if group.requiresPermission {
                Button(L("Cấp quyền", "Grant")) {
                    cleaner.openFullDiskAccessSettings()
                }
                .buttonStyle(PillButton(prominent: true, tint: .orange, compact: true))
            } else {
                Text("\(group.items.count)")
                    .font(.system(size: 9.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.white.opacity(0.07)))

                Text(group.formattedSize)
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(group.totalBytes > 0 ? .white.opacity(0.85) : .white.opacity(0.4))
                    .fixedSize()
            }

            if let root = group.rootURL {
                Button {
                    cleaner.revealInFinder(root)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(HoverPlain(scale: 1.05))
                .help(L("Mở trong Finder", "Reveal in Finder"))
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4.5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(group.isSelected ? 0.06 : 0.03)))
    }

    // MARK: - 2. Gỡ ứng dụng

    private var appsContent: some View {
        HStack(spacing: 8) {
            appsListCard
                .frame(width: 314)
            selectedAppCard
                .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private var appsListCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(L("Ứng dụng đã cài", "Installed Apps"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if cleaner.isScanningApps {
                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                } else {
                    Text("\(cleaner.installedApps.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.55))
                }
            }

            if cleaner.installedApps.isEmpty {
                Spacer()
                Text(cleaner.isScanningApps ? L("Đang quét ứng dụng…", "Scanning applications…") : L("Chưa có dữ liệu.", "No apps loaded."))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    let selectedID = cleaner.selectedApp?.id
                    LazyVStack(spacing: 4) {
                        ForEach(cleaner.installedApps) { app in
                            let selected = selectedID == app.id
                            Button {
                                cleaner.selectedAppID = app.id
                            } label: {
                                HStack(spacing: 7) {
                                    Image(nsImage: CleanerFileIcons.icon(forFile: app.url.path))
                                        .resizable()
                                        .frame(width: 20, height: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.name)
                                            .font(.system(size: 11, weight: .semibold))
                                            .lineLimit(1)
                                        Text(app.leftovers.isEmpty
                                             ? L("Không có tệp thừa", "Clean bundle")
                                             : L("+\(app.leftovers.count) tệp thừa (\(CleanerFormat.bytes(app.leftoverBytes)))",
                                                 "+\(app.leftovers.count) leftovers (\(CleanerFormat.bytes(app.leftoverBytes)))"))
                                            .font(.system(size: 9))
                                            .monospacedDigit()
                                            .foregroundStyle(.white.opacity(0.5))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Text(CleanerFormat.bytes(app.totalBytes))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(selected ? Tab.cleaner.tint : .white.opacity(0.8))
                                        .fixedSize()
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Tab.cleaner.tint.opacity(0.18) : Color.white.opacity(0.04)))
                                .contentShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(HoverPlain(scale: 1.01))
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    @ViewBuilder
    private var selectedAppCard: some View {
        if let app = cleaner.selectedApp {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(nsImage: CleanerFileIcons.icon(forFile: app.url.path))
                        .resizable()
                        .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(L("App \(CleanerFormat.bytes(app.appBytes)) · Thừa \(CleanerFormat.bytes(app.leftoverBytes))",
                               "App \(CleanerFormat.bytes(app.appBytes)) · Leftovers \(CleanerFormat.bytes(app.leftoverBytes))"))
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }

                Divider().overlay(Color.white.opacity(0.08))

                if app.leftovers.isEmpty {
                    Text(L("Không phát hiện cache/preference thừa trong ~/Library.", "No leftover cache or preference files found."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(2)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(app.leftovers.prefix(3)) { item in
                            HStack(spacing: 6) {
                                Text(item.kind.title)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Tab.cleaner.tint)
                                    .frame(width: 106, alignment: .leading)
                                    .lineLimit(1)
                                Text(item.name)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(CleanerFormat.bytes(item.bytes))
                                    .font(.system(size: 9.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.55))
                                    .fixedSize()
                            }
                        }
                        if app.leftovers.count > 3 {
                            Text(L("+ \(app.leftovers.count - 3) mục thừa khác (xem trong Chi tiết)",
                                   "+ \(app.leftovers.count - 3) more item(s) (see Inspect)"))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.45))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    Button(L("Finder", "Finder")) {
                        cleaner.revealInFinder(app.url)
                    }
                    .buttonStyle(PillButton(compact: true))

                    Spacer(minLength: 4)

                    Button(L("Đặt lại", "Reset")) {
                        cleaner.resetApp(app)
                    }
                    .buttonStyle(PillButton(compact: true))
                    .disabled(app.leftovers.isEmpty)

                    Button(L("Gỡ sạch", "Uninstall")) {
                        cleaner.uninstallApp(app, includeLeftovers: true)
                    }
                    .buttonStyle(PillButton(prominent: true, tint: .red, compact: true))
                }
            }
            .padding(10)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
            .hoverCard(tint: .red)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "shippingbox").font(.system(size: 18)).foregroundStyle(Tab.cleaner.tint)
                Text(L("Chọn ứng dụng để xem tệp thừa", "Select an app to inspect leftovers"))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        }
    }

    // MARK: - 3. File lớn & cũ

    private var visibleLargeFiles: [LargeOldFileItem] {
        oldFilesOnly ? cleaner.largeFiles.filter(\.isOld) : cleaner.largeFiles
    }

    private var largeFilesContent: some View {
        let items = visibleLargeFiles
        let totalSum = items.reduce(Int64(0)) { $0 + $1.bytes }
        let thresholds = [50, 100, 250, 500]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                NotchPillMenu(title: ">=\(settings.largeFileMinMB) MB", symbol: "slider.horizontal.3", compact: true) {
                    ForEach(thresholds, id: \.self) { mb in
                        Button {
                            settings.largeFileMinMB = mb
                            cleaner.scanLargeFiles()
                        } label: {
                            HStack {
                                Text(">=\(mb) MB")
                                if settings.largeFileMinMB == mb { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }

                Button {
                    oldFilesOnly.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(L("Chỉ file cũ >\(settings.oldFileDays)n", "Old >\(settings.oldFileDays)d"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(oldFilesOnly ? Color.orange.opacity(0.24) : Color.white.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(oldFilesOnly ? Color.orange.opacity(0.5) : Color.white.opacity(0.1), lineWidth: 1))
                    .foregroundStyle(oldFilesOnly ? Color.orange : .white.opacity(0.75))
                    .contentShape(Capsule())
                }
                .buttonStyle(HoverPlain(scale: 1.03))

                Spacer(minLength: 4)

                if cleaner.isScanningLargeFiles {
                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                } else {
                    Text(L("\(items.count) tệp · \(CleanerFormat.bytes(totalSum))",
                           "\(items.count) files · \(CleanerFormat.bytes(totalSum))"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.6))
                        .fixedSize()
                }

                Button(L("Quét", "Scan")) {
                    cleaner.scanLargeFiles()
                }
                .buttonStyle(PillButton(compact: true))
            }

            if items.isEmpty {
                Spacer()
                Text(cleaner.isScanningLargeFiles
                     ? L("Đang tìm tệp lớn trong thư mục cá nhân…", "Scanning home folders for large files…")
                     : L("Không có tệp nào đạt ngưỡng >= \(settings.largeFileMinMB) MB.", "No files >= \(settings.largeFileMinMB) MB found."))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { file in
                            HStack(spacing: 7) {
                                Image(nsImage: CleanerFileIcons.icon(forFile: file.url.path))
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(file.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                    Text("\(file.folderName) · \(CleanerFormat.shortAge(days: file.ageDays))")
                                        .font(.system(size: 9))
                                        .foregroundStyle(file.isOld ? Color.orange : .white.opacity(0.45))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text(CleanerFormat.bytes(file.bytes))
                                    .font(.system(size: 10.5, weight: .bold))
                                    .monospacedDigit()
                                    .fixedSize()
                                Button {
                                    cleaner.revealInFinder(file.url)
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.white.opacity(0.6))
                                        .frame(width: 20, height: 20)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(HoverPlain(scale: 1.05))
                                .help(L("Hiện trong Finder", "Reveal in Finder"))
                                Button(L("Xoá", "Trash")) {
                                    cleaner.trashLargeFile(file)
                                }
                                .buttonStyle(PillButton(compact: true))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.05)))
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    // MARK: - 4. Khởi động & Lau bàn phím

    private var startupContent: some View {
        HStack(spacing: 8) {
            startupAgentsCard
                .frame(maxWidth: .infinity)
            VStack(spacing: 8) {
                keyboardLockCard
                trashQuickCard
            }
            .frame(width: 248)
        }
        .frame(maxHeight: .infinity)
    }

    private var startupAgentsCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(L("Mục khởi động & Agents", "Startup & Launch Agents"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button(L("Mục đăng nhập", "Login Items")) {
                    cleaner.openLoginItemsSettings()
                }
                .buttonStyle(PillButton(compact: true))
            }

            if cleaner.startupItems.isEmpty {
                Spacer()
                Text(cleaner.isScanningStartup
                     ? L("Đang quét Launch Agents…", "Scanning Launch Agents…")
                     : L("Không tìm thấy Launch Agent của bên thứ ba.", "No third-party Launch Agents found."))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 4) {
                        ForEach(cleaner.startupItems) { item in
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(item.isOrphaned ? Color.orange : (item.isEnabled ? Color.green : Color.white.opacity(0.3)))
                                    .frame(width: 6, height: 6)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 5) {
                                        Text(item.programName)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                        if item.isOrphaned {
                                            Text(L("Mồ côi", "Orphan"))
                                                .font(.system(size: 8.5, weight: .semibold))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.orange.opacity(0.22)))
                                                .foregroundStyle(.orange)
                                                .fixedSize()
                                        }
                                    }
                                    Text("\(item.scope.title) · \(item.label)")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.white.opacity(0.45))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if item.isWritable && item.isOrphaned {
                                    Button {
                                        cleaner.trashStartupPlist(item)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.orange)
                                            .frame(width: 20, height: 20)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(HoverPlain(scale: 1.05))
                                    .help(L("Chuyển LaunchAgent mồ côi vào Thùng rác", "Move orphaned LaunchAgent to Trash"))
                                }
                                if item.isWritable {
                                    Button(item.isEnabled ? L("Tắt", "Off") : L("Bật", "On")) {
                                        cleaner.toggleStartupItem(item)
                                    }
                                    .buttonStyle(PillButton(prominent: item.isEnabled, tint: Tab.cleaner.tint, compact: true))
                                } else {
                                    Button {
                                        cleaner.revealInFinder(item.plistURL)
                                    } label: {
                                        Image(systemName: "folder")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.white.opacity(0.55))
                                            .frame(width: 20, height: 20)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(HoverPlain(scale: 1.05))
                                    .help(item.plistURL.path)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.05)))
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
    }

    private var keyboardLockCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.indigo)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.indigo.opacity(0.18)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Lau bàn phím", "Clean Keyboard"))
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(perms.accessibilityTrusted
                         ? L("Khoá phím \(Int(KeyboardLock.minutes))p · Esc 5× để mở", "Locks \(Int(KeyboardLock.minutes))m · Esc 5× unlock")
                         : L("Cần quyền Trợ năng", "Needs Accessibility"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            HStack {
                Spacer(minLength: 0)
                if perms.accessibilityTrusted {
                    Button(L("Khoá phím", "Lock Keys")) { KeyboardLock.shared.lock() }
                        .buttonStyle(PillButton(prominent: true, tint: .indigo, compact: true))
                } else {
                    NotchPillMenu(
                        title: L("Cấp quyền", "Grant"),
                        symbol: "lock.open",
                        compact: true,
                        prominent: true,
                        tint: .indigo
                    ) {
                        Button(L("Đặt lại quyền cũ & cấp lại…", "Reset & Re-grant…")) {
                            Access.resetAndGrant()
                        }
                        Button(L("Mở Cài đặt Trợ năng…", "Open Accessibility Settings…")) {
                            Access.grant()
                        }
                        Button(L("Hiện app trong Finder", "Show App in Finder")) {
                            Access.revealAppInFinder()
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .hoverCard(tint: .indigo)
    }

    private var trashQuickCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Thùng rác", "Trash Bin"))
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                if let disk = cleaner.disk {
                    if let tb = disk.trashBytes {
                        Text(CleanerFormat.bytes(tb))
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    } else if disk.trashRequiresFDA {
                        Text(L("Cần Toàn ổ đĩa", "Needs Full Disk"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            Button(L("Mở", "Open")) {
                cleaner.openTrash()
            }
            .buttonStyle(PillButton(compact: true))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: NotchTokens.cardCornerRadius).fill(Color.white.opacity(0.07)))
        .hoverCard(tint: .red)
    }
}
