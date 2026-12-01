// Super Notch — Cửa sổ chi tiết Trình dọn dẹp & Gỡ ứng dụng (Giai đoạn 5).

import AppKit
import QuickLookUI
import SwiftUI

@MainActor
final class CleanerQuickLookPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = CleanerQuickLookPreview()
    nonisolated(unsafe) private var previewURL: URL?

    func preview(_ url: URL) {
        previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
        panel.orderFrontRegardless()
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL != nil ? 1 : 0
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURL as NSURL?
    }
}

@MainActor
final class CleanerDetailWindow {
    static let shared = CleanerDetailWindow()

    private var window: NSWindow?
    private let state = CleanerDetailState()

    private init() {}

    func lowerLevel() {
        window?.level = .normal
    }

    func show(tab: CleanerSubTab) {
        show(section: CleanerDetailSection(subTab: tab))
    }

    func show(section: CleanerDetailSection? = nil) {
        if let section {
            state.selectedSection = section
        }
        CleanerManager.shared.scanAllIfNeeded()

        if window == nil {
            let root = CleanerDetailView(state: state)
            let controller = NSHostingController(rootView: root)
            let w = NSWindow(contentViewController: controller)
            w.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = L("Super Notch · Dọn dẹp & Gỡ ứng dụng", "Super Notch · Cleaner & Uninstaller")
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 860, height: 520)
            w.setContentSize(NSSize(width: 900, height: 590))
            if !w.setFrameAutosaveName("SuperNotchCleanerDetail") {
                w.center()
            }
            w.collectionBehavior.insert(.moveToActiveSpace)
            window = w
        }
        guard let w = window else { return }
        w.level = .normal
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
    }
}

@MainActor
final class CleanerDetailState: ObservableObject {
    @Published var selectedSection: CleanerDetailSection = .junk
    @Published var searchQuery: String = ""
    @Published var oldOnly: Bool = false
    @Published var largeFileKind: LargeFileKind = .all
}

struct CleanerDetailView: View {
    @ObservedObject var state: CleanerDetailState
    @ObservedObject private var cleaner = CleanerManager.shared
    @ObservedObject private var settings = CleanerSettings.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            cleaner.scanAllIfNeeded()
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Dọn dẹp & Gỡ app", "Cleaner Studio"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text(L("Kiểm tra kỹ trước khi dọn · Mặc định vào Thùng rác", "Inspect before cleaning · Trash-first safety"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 38)
            .padding(.horizontal, 14)

            storageSidebarCard
                .padding(.horizontal, 12)

            VStack(spacing: 4) {
                ForEach(CleanerDetailSection.allCases) { section in
                    sidebarRow(section)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            VStack(spacing: 6) {
                Button {
                    cleaner.scanAll()
                } label: {
                    Label(L("Quét toàn bộ", "Rescan All"), systemImage: "arrow.clockwise")
                }
                .glassButton(prominent: true, fullWidth: true)

                Button {
                    cleaner.openTrash()
                } label: {
                    Label(L("Mở Thùng rác", "Open Trash"), systemImage: "trash")
                }
                .glassButton(fullWidth: true)
            }
            .padding(12)
        }
        .frame(width: 224)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .ignoresSafeArea(.container, edges: .top)
    }

    private func sidebarRow(_ section: CleanerDetailSection) -> some View {
        let selected = state.selectedSection == section
        return Button {
            state.selectedSection = section
        } label: {
            HStack(spacing: 8) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .frame(width: 18)
                Text(section.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                Spacer()
                Text(sidebarBadge(for: section))
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(WindowRowButtonStyle(cornerRadius: 8))
    }

    private func sidebarBadge(for section: CleanerDetailSection) -> String {
        switch section {
        case .junk: return CleanerFormat.bytes(cleaner.selectedJunkBytes)
        case .apps: return "\(cleaner.installedApps.count)"
        case .largeFiles: return "\(cleaner.largeFiles.count)"
        case .startup: return "\(cleaner.startupItems.count)"
        case .maintenance:
            let orphanCount = cleaner.startupItems.filter(\.isOrphaned).count
            return orphanCount > 0 ? "\(orphanCount)" : "\(MaintenanceTaskKind.allCases.count)"
        }
    }

    private var storageSidebarCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(CleanerFormat.bootVolumeName)
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if let disk = cleaner.disk {
                    Text(L("Trống \(CleanerFormat.bytes(disk.availableBytes))", "\(CleanerFormat.bytes(disk.availableBytes)) free"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.1))
                    if let disk = cleaner.disk {
                        let usedW = max(4, g.size.width * disk.usedFraction)
                        let purgeFrac = disk.purgeableBytes >= 100_000_000
                            ? min(max(0, 1 - disk.usedFraction), disk.purgeableFraction)
                            : 0
                        let purgeW = max(0, g.size.width * purgeFrac)
                        HStack(spacing: 1) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(disk.usedFraction > 0.88 ? NotchPalette.warning : Color.accentColor)
                                .frame(width: usedW)
                            if purgeW > 1 {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.accentColor.opacity(0.35))
                                    .frame(width: purgeW)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .frame(height: 6)
            if let disk = cleaner.disk {
                HStack {
                    Text(L("Tổng \(CleanerFormat.bytes(disk.totalBytes))", "Total \(CleanerFormat.bytes(disk.totalBytes))"))
                    Spacer()
                    if let tb = disk.trashBytes {
                        Text(L("Rác: \(CleanerFormat.bytes(tb))", "Trash: \(CleanerFormat.bytes(tb))"))
                    }
                }
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                if disk.purgeableBytes >= 100_000_000 {
                    Text(L("Có thể dọn: \(CleanerFormat.bytes(disk.purgeableBytes))",
                           "Purgeable: \(CleanerFormat.bytes(disk.purgeableBytes))"))
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .softCard(cornerRadius: 12)
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider()
            Group {
                switch state.selectedSection {
                case .junk: junkDetailView
                case .apps: appsDetailView
                case .largeFiles: largeFilesDetailView
                case .startup: startupDetailView
                case .maintenance: maintenanceDetailView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Text(state.selectedSection.title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
            Spacer()
            if state.selectedSection != .maintenance {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField(L("Tìm tên tệp hoặc ứng dụng…", "Filter by name or path…"), text: $state.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !state.searchQuery.isEmpty {
                        Button {
                            state.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(WindowIconButtonStyle(size: 18))
                        .help(L("Xoá từ khoá tìm kiếm", "Clear search"))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(width: 210)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    // MARK: - 1. System Junk

    private var junkDetailView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Đã chọn dọn: \(CleanerFormat.bytes(cleaner.selectedJunkBytes))",
                           "Selected to clean: \(CleanerFormat.bytes(cleaner.selectedJunkBytes))"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                    if let status = cleaner.statusMessage {
                        Text(status)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(settings.moveToTrashByDefault
                             ? L("Mọi tệp đã chọn sẽ được chuyển an toàn vào Thùng rác (trừ mục Thùng rác).",
                                 "Selected files move safely into Trash (except Trash Bin items).")
                             : L("Đang bật xoá trực tiếp không qua Thùng rác (có hộp thoại xác nhận).",
                                 "Permanent delete mode enabled (asks confirmation)."))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(L("Chọn tất cả", "Select All")) { cleaner.setAllJunkSelected(true) }
                    .glassButton()
                Button(L("Bỏ chọn", "Deselect")) { cleaner.setAllJunkSelected(false) }
                    .glassButton()
                Button {
                    cleaner.cleanSelectedJunk()
                } label: {
                    Label(cleaner.isCleaningJunk ? L("Đang dọn…", "Cleaning…") : L("Dọn đã chọn", "Clean Selected"), systemImage: "sparkles")
                }
                .glassButton(prominent: true)
                .disabled(cleaner.isCleaningJunk || cleaner.selectedJunkBytes == 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(filteredJunkGroups) { group in
                        junkGroupCard(group)
                    }
                }
                .padding(16)
            }
        }
    }

    private var filteredJunkGroups: [JunkScanGroup] {
        let q = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return cleaner.junkGroups }
        return cleaner.junkGroups.compactMap { g in
            if g.category.title.lowercased().contains(q) { return g }
            let sub = g.items.filter { $0.name.lowercased().contains(q) }
            guard !sub.isEmpty else { return nil }
            var copy = g
            copy.items = sub
            copy.totalBytes = sub.reduce(0) { $0 + $1.bytes }
            return copy
        }
    }

    private func junkGroupCard(_ group: JunkScanGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    cleaner.setJunkCategory(group.category, selected: !group.isSelected)
                } label: {
                    Image(systemName: group.isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(group.isSelected ? Color.accentColor : .secondary)
                }
                .buttonStyle(WindowIconButtonStyle(size: 24))

                Image(systemName: group.category.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 1) {
                    Text(group.category.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(group.category.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if group.requiresPermission {
                    Button(L("Cấp quyền Toàn ổ đĩa…", "Full Disk Access…")) {
                        cleaner.openFullDiskAccessSettings()
                    }
                    .glassButton()
                }

                Text(L("\(group.items.count) mục · \(group.formattedSize)", "\(group.items.count) items · \(group.formattedSize)"))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(group.totalBytes > 0 ? .primary : .secondary)

                if let root = group.rootURL {
                    Button {
                        cleaner.revealInFinder(root)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(WindowIconButtonStyle(size: 24))
                    .help(L("Mở thư mục trong Finder", "Reveal folder in Finder"))
                }
            }

            if !group.items.isEmpty {
                Divider()
                VStack(spacing: 4) {
                    ForEach(group.items.prefix(12)) { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text(item.name)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                            Spacer()
                            Text(CleanerFormat.bytes(item.bytes))
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button {
                                cleaner.revealInFinder(item.url)
                            } label: {
                                Image(systemName: "arrow.up.forward.square")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(WindowIconButtonStyle(size: 20))
                            .help(L("Hiện trong Finder", "Reveal in Finder"))
                        }
                    }
                    if group.items.count > 12 {
                        Text(L("… và \(group.items.count - 12) mục nhỏ hơn khác", "… and \(group.items.count - 12) smaller item(s)"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(12)
        .softCard(cornerRadius: 12)
    }

    // MARK: - 2. App Uninstaller

    private var filteredApps: [InstalledAppInfo] {
        let q = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return cleaner.installedApps }
        return cleaner.installedApps.filter {
            $0.name.lowercased().contains(q) || $0.bundleIdentifier.lowercased().contains(q)
        }
    }

    private var appsDetailView: some View {
        HStack(spacing: 0) {
            ScrollView {
                let selectedID = cleaner.selectedApp?.id
                LazyVStack(spacing: 4) {
                    ForEach(filteredApps) { app in
                        let sel = selectedID == app.id
                        Button {
                            cleaner.selectedAppID = app.id
                        } label: {
                            HStack(spacing: 8) {
                                Image(nsImage: CleanerFileIcons.icon(forFile: app.url.path))
                                    .resizable()
                                    .frame(width: 24, height: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                    Text(app.leftovers.isEmpty
                                         ? app.version
                                         : L("\(app.leftovers.count) tệp thừa (+\(CleanerFormat.bytes(app.leftoverBytes)))",
                                             "\(app.leftovers.count) leftovers (+\(CleanerFormat.bytes(app.leftoverBytes)))"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(CleanerFormat.bytes(app.totalBytes))
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(sel ? Color.accentColor : .secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(sel ? Color.accentColor.opacity(0.14) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(WindowRowButtonStyle(cornerRadius: 8))
                    }
                }
                .padding(10)
            }
            .frame(width: 240)

            Divider()

            if let app = cleaner.selectedApp {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                Image(nsImage: CleanerFileIcons.icon(forFile: app.url.path))
                                    .resizable()
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                        .font(.system(size: 16, weight: .bold))
                                        .lineLimit(1)
                                    Text("\(app.bundleIdentifier.isEmpty ? app.url.path : app.bundleIdentifier)\(app.version.isEmpty ? "" : " · v\(app.version)")\(app.lastUsedText.map { L(" · Mở lần cuối \($0)", " · Last used \($0)") } ?? "")")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 0)
                            }

                            HStack(spacing: 8) {
                                Button {
                                    cleaner.revealInFinder(app.url)
                                } label: {
                                    Label("Finder", systemImage: "folder")
                                }
                                .glassButton()

                                Spacer()

                                Button {
                                    cleaner.resetApp(app)
                                } label: {
                                    Label(L("Đặt lại", "Reset"), systemImage: "arrow.counterclockwise")
                                }
                                .glassButton()
                                .disabled(app.leftovers.isEmpty)

                                Button {
                                    cleaner.uninstallApp(app, includeLeftovers: true)
                                } label: {
                                    Label(L("Gỡ sạch", "Uninstall"), systemImage: "trash")
                                }
                                .glassButton(prominent: true)
                            }
                        }

                        HStack(spacing: 10) {
                            statPill(L("Gói .app", ".app Bundle"), value: CleanerFormat.bytes(app.appBytes))
                            statPill(L("Tệp thừa Library", "Library Leftovers"), value: "\(app.leftovers.count) · \(CleanerFormat.bytes(app.leftoverBytes))")
                            statPill(L("Tổng giải phóng", "Total Reclaim"), value: CleanerFormat.bytes(app.totalBytes))
                        }

                        Divider()

                        if app.leftovers.isEmpty {
                            Text(L("Không phát hiện tệp cấu hình hoặc cache thừa trong ~/Library.",
                                   "No related leftovers detected in ~/Library."))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        } else {
                            Text(L("Tệp thừa phát hiện được:", "Detected leftovers:"))
                                .font(.system(size: 12.5, weight: .semibold))
                            VStack(spacing: 6) {
                                ForEach(app.leftovers) { item in
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                            Text("\(item.kind.title) · \(item.url.path)")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        Spacer()
                                        Text(CleanerFormat.bytes(item.bytes))
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .monospacedDigit()
                                        Button {
                                            cleaner.revealInFinder(item.url)
                                        } label: {
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.system(size: 11))
                                        }
                                        .buttonStyle(WindowIconButtonStyle(size: 22))
                                        .help(L("Hiện trong Finder", "Reveal in Finder"))
                                    }
                                    .padding(8)
                                    .softCard(cornerRadius: 8)
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            } else {
                Spacer()
            }
        }
    }

    private func statPill(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .bold)).monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .softCard(cornerRadius: 10)
    }

    // MARK: - 3. Large & Old Files

    private var largeFileKindCounts: [LargeFileKind: Int] {
        let q = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var counts: [LargeFileKind: Int] = [:]
        var total = 0
        for item in cleaner.largeFiles {
            if state.oldOnly && !item.isOld { continue }
            if !q.isEmpty && !item.name.lowercased().contains(q) && !item.folderName.lowercased().contains(q) { continue }
            total += 1
            counts[item.fileKind, default: 0] += 1
        }
        counts[.all] = total
        return counts
    }

    private var filteredLargeFiles: [LargeOldFileItem] {
        let q = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return cleaner.largeFiles.filter { item in
            if state.oldOnly && !item.isOld { return false }
            if state.largeFileKind != .all && item.fileKind != state.largeFileKind { return false }
            if !q.isEmpty && !item.name.lowercased().contains(q) && !item.folderName.lowercased().contains(q) { return false }
            return true
        }
    }

    private var largeFilesDetailView: some View {
        let counts = largeFileKindCounts
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(L("Ngưỡng:", "Threshold:"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Picker("", selection: $settings.largeFileMinMB) {
                        Text("50 MB").tag(50)
                        Text("100 MB").tag(100)
                        Text("250 MB").tag(250)
                        Text("500 MB").tag(500)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: settings.largeFileMinMB) { cleaner.scanLargeFiles() }

                    Toggle(L("Cũ >\(settings.oldFileDays) ngày", "Old >\(settings.oldFileDays)d"), isOn: $state.oldOnly)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .fixedSize()

                    Spacer()

                    Button {
                        cleaner.scanLargeFiles()
                    } label: {
                        Label(L("Quét lại", "Rescan"), systemImage: "arrow.clockwise")
                    }
                    .glassButton()
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(LargeFileKind.allCases) { kind in
                            let selected = state.largeFileKind == kind
                            let count = counts[kind, default: 0]
                            Button {
                                state.largeFileKind = kind
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: kind.symbol)
                                        .font(.system(size: 10.5))
                                    Text("\(kind.title) (\(count))")
                                        .font(.system(size: 11, weight: .medium))
                                        .monospacedDigit()
                                }
                            }
                            .glassButton(prominent: selected)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(filteredLargeFiles) { file in
                        HStack(spacing: 10) {
                            Image(nsImage: CleanerFileIcons.icon(forFile: file.url.path))
                                .resizable()
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(file.folderName)
                                    Text("·")
                                    Text(CleanerFormat.shortAge(days: file.ageDays))
                                    if file.isOld {
                                        Text(L("File cũ", "Old"))
                                            .font(.system(size: 9.5, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(CleanerFormat.bytes(file.bytes))
                                .font(.system(size: 12.5, weight: .bold))
                                .monospacedDigit()
                            Button {
                                CleanerQuickLookPreview.shared.preview(file.url)
                            } label: {
                                Image(systemName: "eye")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(WindowIconButtonStyle(size: 24))
                            .help(L("Xem nhanh (Quick Look)", "Quick Look"))

                            Button {
                                cleaner.revealInFinder(file.url)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(WindowIconButtonStyle(size: 24))
                            Button {
                                cleaner.trashLargeFile(file)
                            } label: {
                                Label(L("Thùng rác", "Trash"), systemImage: "trash")
                            }
                            .glassButton()
                        }
                        .padding(10)
                        .softCard(cornerRadius: 10)
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: - 4. Startup Items

    private var filteredStartupItems: [StartupAgentItem] {
        let q = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return cleaner.startupItems }
        return cleaner.startupItems.filter {
            $0.programName.lowercased().contains(q) || $0.label.lowercased().contains(q)
        }
    }

    private var startupDetailView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L("Launch Agents của bạn có thể bật/tắt trực tiếp; mục hệ thống mở trong Cài đặt Đăng nhập hoặc Finder.",
                       "User Launch Agents toggle directly; global system agents open in Login Items or Finder."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("Mở Login Items…", "Open Login Items…")) {
                    cleaner.openLoginItemsSettings()
                }
                .glassButton()
                Button {
                    cleaner.scanStartupItems()
                } label: {
                    Label(L("Làm mới", "Refresh"), systemImage: "arrow.clockwise")
                }
                .glassButton()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(filteredStartupItems) { item in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(item.isOrphaned ? Color.orange : (item.isEnabled ? Color.green : Color.secondary.opacity(0.4)))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.programName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                    let scopeWarning = item.scope != .userAgent
                                    Text(item.scope.title)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(scopeWarning ? NotchPalette.warning.opacity(0.14) : Color.primary.opacity(0.08)))
                                        .foregroundStyle(scopeWarning ? NotchPalette.warning : .secondary)
                                    if item.isOrphaned {
                                        Text(L("Mồ côi", "Orphan"))
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.orange.opacity(0.2)))
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text(item.label)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if item.isOrphaned, let exe = item.executablePath {
                                    Text(L("Thiếu tệp chạy: \(exe)", "Missing executable: \(exe)"))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.orange)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer()
                            Button {
                                cleaner.revealInFinder(item.plistURL)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(WindowIconButtonStyle(size: 24))
                            .help(item.plistURL.path)

                            if item.isWritable {
                                Button {
                                    cleaner.trashStartupPlist(item)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(item.isOrphaned ? .orange : .secondary)
                                }
                                .buttonStyle(WindowIconButtonStyle(size: 24))
                                .help(L("Chuyển tệp .plist vào Thùng rác", "Move .plist to Trash"))

                                Button(item.isEnabled ? L("Tắt", "Disable") : L("Bật", "Enable")) {
                                    cleaner.toggleStartupItem(item)
                                }
                                .glassButton(prominent: item.isEnabled)
                            }
                        }
                        .padding(10)
                        .softCard(cornerRadius: 10)
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: - 5. Safe Maintenance

    private var maintenanceDetailView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L("Tác vụ bảo trì hệ thống an toàn, chạy trong phạm vi người dùng (không đòi quyền root và không chạm dữ liệu cá nhân).",
                       "Safe user-scoped macOS maintenance scripts. No admin elevation required and zero risk to project files."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                if let msg = cleaner.statusMessage {
                    Text(msg)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(MaintenanceTaskKind.allCases) { kind in
                        let running = cleaner.runningMaintenanceTask == kind
                        let resultText = cleaner.maintenanceResults[kind]
                        HStack(spacing: 12) {
                            Image(systemName: kind.symbol)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.08)))

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(kind.title)
                                        .font(.system(size: 13, weight: .semibold))
                                    if kind == .cleanOrphanedAgents {
                                        let count = cleaner.startupItems.filter { $0.isWritable && $0.isOrphaned }.count
                                        if count > 0 {
                                            Text("\(count)")
                                                .font(.system(size: 10, weight: .bold))
                                                .monospacedDigit()
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.orange.opacity(0.2)))
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                }
                                Text(kind.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let resultText {
                                    Text(resultText)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }

                            Spacer(minLength: 8)

                            if running {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: 68)
                            } else {
                                Button(L("Chạy ngay", "Run")) {
                                    cleaner.runMaintenance(kind)
                                }
                                .glassButton(prominent: kind == .cleanOrphanedAgents && cleaner.startupItems.contains { $0.isWritable && $0.isOrphaned })
                                .disabled(cleaner.runningMaintenanceTask != nil)
                            }
                        }
                        .padding(10)
                        .softCard(cornerRadius: 11)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }
}
