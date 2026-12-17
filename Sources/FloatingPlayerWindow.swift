// Super Notch — Trình phát nhạc nổi (Floating Player) kèm lời bài hát đồng bộ karaoke & hàng chờ Up Next.

import AppKit
import SwiftUI

enum FloatingPlayerMode: String, CaseIterable, Identifiable {
    case compact
    case lyrics
    case upNext

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return L("Gọn", "Compact")
        case .lyrics: return L("Lời", "Lyrics")
        case .upNext: return L("Tiếp theo", "Up Next")
        }
    }

    var symbol: String {
        switch self {
        case .compact: return "rectangle.compress.vertical"
        case .lyrics: return "quote.bubble"
        case .upNext: return "list.bullet"
        }
    }

    var panelSize: CGSize {
        switch self {
        case .compact: return CGSize(width: 332, height: 146)
        case .lyrics: return CGSize(width: 348, height: 338)
        case .upNext: return CGSize(width: 348, height: 292)
        }
    }
}

private final class FloatingMusicPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingPlayerController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = FloatingPlayerController()

    @Published var isOpen: Bool = false
    @Published var mode: FloatingPlayerMode = .lyrics {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "floatingPlayerMode")
            resizePanelForMode(animated: true)
        }
    }

    private var panel: FloatingMusicPanel?
    private weak var model: NotchModel?

    private override init() {
        super.init()
        if let raw = UserDefaults.standard.string(forKey: "floatingPlayerMode"),
           let saved = FloatingPlayerMode(rawValue: raw) {
            self.mode = saved
        }
    }

    func toggle(model: NotchModel, initialMode: FloatingPlayerMode? = nil) {
        if isOpen && panel?.isVisible == true {
            if let initialMode, initialMode != mode {
                mode = initialMode
            } else {
                close()
            }
        } else {
            show(model: model, initialMode: initialMode)
        }
    }

    func show(model: NotchModel, initialMode: FloatingPlayerMode? = nil) {
        // Khối Nhạc tắt thì không mở trình phát nổi (từ bất kỳ lối vào nào).
        guard FeatureCenter.shared.isEnabled(.media) else { return }
        self.model = model
        if let initialMode {
            self.mode = initialMode
        }
        AppDelegate.shared?.controller.collapse(restoreFocus: false)

        if panel == nil {
            let sz = mode.panelSize
            let p = FloatingMusicPanel(
                contentRect: CGRect(origin: .zero, size: sz),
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

            let host = NSHostingView(rootView: FloatingPlayerRootView(m: model, ctrl: self))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            p.contentView = host
            panel = p
            restorePosition()
        } else if let p = panel, p.contentView == nil {
            let host = NSHostingView(rootView: FloatingPlayerRootView(m: model, ctrl: self))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            p.contentView = host
            resizePanelForMode(animated: false)
        }

        panel?.level = .floating
        panel?.sharingType = Prefs.hideFloatingFromScreenSharing ? .none : .readOnly
        panel?.orderFrontRegardless()
        isOpen = true

        if let np = model.nowPlaying {
            MediaExtrasService.shared.onTrackChanged(np)
            LyricsService.shared.loadIfNeeded(for: np)
        }
    }

    func close() {
        savePosition()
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

    func windowDidMove(_ notification: Notification) {
        savePosition()
    }

    private func resizePanelForMode(animated: Bool) {
        guard let panel else { return }
        let targetSize = mode.panelSize
        var frame = panel.frame
        let topY = frame.maxY
        frame.size = targetSize
        frame.origin.y = topY - targetSize.height
        frame = clampToVisibleScreen(frame)
        panel.setFrame(frame, display: true, animate: animated)
    }

    private func restorePosition() {
        guard let panel else { return }
        let sz = mode.panelSize
        let ud = UserDefaults.standard
        if ud.object(forKey: "floatingPlayerOriginX") != nil,
           ud.object(forKey: "floatingPlayerOriginY") != nil {
            let x = ud.double(forKey: "floatingPlayerOriginX")
            let y = ud.double(forKey: "floatingPlayerOriginY")
            let clamped = clampToVisibleScreen(CGRect(origin: CGPoint(x: x, y: y), size: sz))
            panel.setFrame(clamped, display: true)
            return
        }
        let vis = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(x: vis.maxX - sz.width - 24, y: vis.minY + 28)
        panel.setFrame(CGRect(origin: origin, size: sz), display: true)
    }

    private func savePosition() {
        guard let origin = panel?.frame.origin else { return }
        UserDefaults.standard.set(origin.x, forKey: "floatingPlayerOriginX")
        UserDefaults.standard.set(origin.y, forKey: "floatingPlayerOriginY")
    }

    private func clampToVisibleScreen(_ rect: CGRect) -> CGRect {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let vis = (screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)).insetBy(dx: 10, dy: 10)
        let x = min(max(rect.origin.x, vis.minX), max(vis.minX, vis.maxX - rect.width))
        let y = min(max(rect.origin.y, vis.minY), max(vis.minY, vis.maxY - rect.height))
        return CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: rect.size)
    }
}

// MARK: - Giao diện Trình phát nổi

private struct FloatingPlayerRootView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject var ctrl: FloatingPlayerController
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var extras = MediaExtrasService.shared

    var body: some View {
        VStack(spacing: 10) {
            topBar
            if let np = m.nowPlaying, !np.title.isEmpty {
                playerHeader(np)
                if ctrl.mode == .lyrics {
                    Divider().overlay(Color.white.opacity(0.08))
                    lyricsBody(np)
                } else if ctrl.mode == .upNext {
                    Divider().overlay(Color.white.opacity(0.08))
                    upNextBody
                }
            } else {
                emptyState
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(GlassBackdrop(radius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
        )
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(FloatingPlayerMode.allCases) { item in
                    Button {
                        withAnimation(HoverAnim.layout) {
                            ctrl.mode = item
                        }
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(NotchChipStyle(selected: ctrl.mode == item, tint: Tab.media.tint))
                }
            }
            Spacer(minLength: 4)
            if ctrl.mode == .lyrics, let np = m.nowPlaying {
                NotchMiniIconButton(
                    symbol: "arrow.clockwise",
                    size: 24,
                    iconSize: 10.5,
                    help: L("Tải lại lời bài hát", "Reload lyrics")
                ) {
                    lyrics.loadIfNeeded(for: np, force: true)
                }
            }
            NotchMiniIconButton(
                symbol: "xmark",
                size: 24,
                iconSize: 10.5,
                help: L("Đóng trình phát nổi", "Close Floating Player")
            ) {
                ctrl.close()
            }
        }
    }

    private func playerHeader(_ np: NowPlaying) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ArtworkView(image: m.artwork, size: 54, radius: 11)
                    .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(np.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Text(np.artist.isEmpty ? np.album : np.artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                    HStack(spacing: 10) {
                        NotchMiniIconButton(
                            symbol: "backward.fill",
                            size: 26,
                            iconSize: 11,
                            help: L("Bài trước", "Previous track")
                        ) {
                            MediaHub.shared?.command("prev")
                        }
                        NotchMiniIconButton(
                            symbol: np.playing ? "pause.fill" : "play.fill",
                            size: 28,
                            iconSize: 12,
                            tint: Tab.media.tint,
                            prominent: true,
                            help: np.playing ? L("Tạm dừng", "Pause") : L("Phát", "Play")
                        ) {
                            MediaHub.shared?.command("toggle")
                        }
                        NotchMiniIconButton(
                            symbol: "forward.fill",
                            size: 26,
                            iconSize: 11,
                            help: L("Bài tiếp theo", "Next track")
                        ) {
                            MediaHub.shared?.command("next")
                        }
                        Spacer(minLength: 0)
                        if extras.isAppleMusicTrack {
                            let fav = extras.isFavorited == true
                            NotchMiniIconButton(
                                symbol: fav ? "heart.fill" : "heart",
                                size: 26,
                                iconSize: 11.5,
                                tint: fav ? Color(red: 1.0, green: 0.28, blue: 0.48) : nil,
                                help: fav ? L("Bỏ yêu thích", "Unfavorite") : L("Yêu thích bài này", "Favorite track")
                            ) {
                                extras.toggleFavorite()
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }

            if np.duration > 0 {
                // Nhạc tạm dừng thì vị trí đứng yên: chỉ vẽ lại khi đang phát.
                TimelineView(.periodic(from: .now, by: np.playing ? 0.5 : 3600)) { ctx in
                    let pos = np.position(at: ctx.date)
                    VStack(spacing: 3) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.16))
                                Capsule().fill(Color.white.opacity(0.92))
                                    .frame(width: g.size.width * CGFloat(pos / max(np.duration, 1)))
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { loc in
                                guard g.size.width > 0 else { return }
                                let frac = min(max(Double(loc.x / g.size.width), 0), 1)
                                MediaHub.shared?.command("seek \(frac * np.duration)")
                            }
                        }
                        .frame(height: 4)
                        HStack {
                            Text(formatClock(pos)).monospacedDigit()
                            Spacer()
                            Text("-" + formatClock(max(0, np.duration - pos))).monospacedDigit()
                        }
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func lyricsBody(_ np: NowPlaying) -> some View {
        if lyrics.isLoading {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("Đang tìm lời bài hát…", "Searching lyrics…"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let payload = lyrics.payload, payload.hasSynced {
            TimelineView(.periodic(from: .now, by: np.playing ? 0.25 : 3600)) { ctx in
                let pos = np.position(at: ctx.date)
                let activeIdx = LRCParser.activeLineIndex(in: payload.synced, at: pos)
                SyncedLyricsScrollView(lines: payload.synced, activeIndex: activeIdx) { line in
                    MediaHub.shared?.command("seek \(line.time)")
                }
            }
        } else if let payload = lyrics.payload, let plain = payload.plainText, !plain.isEmpty {
            ScrollView {
                Text(plain)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineSpacing(4)
                    .padding(.vertical, 4)
            }
        } else if lyrics.payload?.instrumental == true {
            VStack(spacing: 6) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 20))
                    .foregroundStyle(Tab.media.tint)
                Text(L("Nhạc không lời", "Instrumental track"))
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.5))
                Text(lyrics.onlineLookupEnabled
                     ? L("Không tìm thấy lời bài hát", "No lyrics found")
                     : L("Tra lời trực tuyến đang tắt", "Online lyrics lookup is off"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                if !lyrics.onlineLookupEnabled {
                    Button(L("Bật tra lời LRCLIB", "Enable LRCLIB lookup")) {
                        lyrics.onlineLookupEnabled = true
                        lyrics.loadIfNeeded(for: np, force: true)
                    }
                    .buttonStyle(NotchButtonStyle(.tinted, tint: Tab.media.tint))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var upNextBody: some View {
        if !extras.isAppleMusicTrack {
            VStack(spacing: 6) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.5))
                Text(L("Hàng chờ Up Next hỗ trợ Apple Music", "Up Next queue is available for Apple Music"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if extras.isShuffling {
            VStack(spacing: 6) {
                Image(systemName: "shuffle")
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.5))
                Text(L("Đang phát ngẫu nhiên nên chưa biết bài kế tiếp", "Shuffle is on, so the next song isn't known yet"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if extras.upNext.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "music.note")
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.5))
                Text(L("Không có bài kế tiếp trong danh sách phát", "No upcoming tracks in current playlist"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(extras.upNext) { item in
                        Button {
                            extras.playUpNext(item)
                        } label: {
                            HStack(spacing: 8) {
                                Text("\(item.id)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.45))
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.92))
                                        .lineLimit(1)
                                    if !item.artist.isEmpty {
                                        Text(item.artist)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.white.opacity(0.55))
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 4)
                                if item.duration > 0 {
                                    Text(formatClock(item.duration))
                                        .font(.system(size: 10.5))
                                        .monospacedDigit()
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(NotchRowButtonStyle())
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note")
                .font(.system(size: 20))
                .foregroundStyle(.white.opacity(0.55))
            Text(L("Chưa có nhạc đang phát", "Nothing playing"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.78))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SyncedLyricsScrollView: View {
    let lines: [LRCLine]
    let activeIndex: Int?
    let onTapLine: (LRCLine) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { idx, line in
                        let isActive = idx == activeIndex
                        let isPast = (activeIndex ?? -1) > idx
                        Button {
                            onTapLine(line)
                        } label: {
                            Text(line.text)
                                .font(.system(size: isActive ? 13.5 : 12, weight: isActive ? .semibold : .regular))
                                .foregroundStyle(
                                    isActive
                                        ? Color.white
                                        : Color.white.opacity(isPast ? 0.36 : 0.62)
                                )
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(NotchRowButtonStyle(selected: isActive, tint: Tab.media.tint))
                        .id(line.id)
                    }
                }
                .padding(.vertical, 8)
            }
            .onAppear {
                if let activeIndex, activeIndex < lines.count {
                    proxy.scrollTo(lines[activeIndex].id, anchor: .center)
                }
            }
            .onChange(of: activeIndex) { _, newIdx in
                guard let newIdx, newIdx < lines.count else { return }
                withAnimation(HoverAnim.layout) {
                    proxy.scrollTo(lines[newIdx].id, anchor: .center)
                }
            }
        }
    }
}
