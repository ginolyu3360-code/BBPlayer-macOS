import SwiftUI
import BBPlayerCore

extension AppModel {
    func toggleCurrentTrackLike() {
        guard !isRestoringLibrary, let track = player.currentTrack, track.source == "bilibili" else { return }
        do {
            let next = try !database.isLiked(trackID: track.id)
            try database.setLiked(next, track: track)
            currentTrackIsLiked = next
        } catch { message = error.localizedDescription }
    }
}

enum MosaicTile {
    static func frames(count: Int, side: CGFloat) -> [CGRect] {
        let half = side / 2
        return (0..<min(4, max(0, count))).map { index in
            let fullHeight = count == 2 || (count == 3 && index == 0)
            let right = count == 3 ? index > 0 : index % 2 == 1
            return CGRect(x: right ? half : 0, y: index >= 2 ? half : 0,
                          width: count == 1 ? side : half, height: fullHeight || count == 1 ? side : half)
        }
    }
}

struct PlaylistMosaic: View {
    let model: AppModel
    let playlist: Playlist
    @AppStorage("playlist-single-cover") private var singleCover = false
    @State private var covers: [URL] = []
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = model.playlistCover(for: playlist) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else if let url = playlist.coverURL {
                    Artwork(url: url, radius: 0)
                } else if !singleCover && covers.count > 1 {
                    GeometryReader { [covers] proxy in
                        let tiles = MosaicTile.frames(count: covers.count, side: proxy.size.width)
                        ForEach(tiles.indices, id: \.self) { i in
                            let tile = tiles[i]
                            Artwork(url: covers[i], radius: 0)
                                .frame(width: tile.width, height: tile.height).clipped()
                                .offset(x: tile.minX, y: tile.minY)
                        }
                    }
                } else {
                    Artwork(url: covers.first, radius: 0, seed: playlist.id)
                }
            }
            .scaleEffect(hovered && !reduceMotion ? 1.035 : 1)
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(alignment: .bottomTrailing) {
                if hovered {
                    Image(systemName: "arrow.up.right").font(.headline).foregroundStyle(.white)
                        .frame(width: 32, height: 32).background(.black.opacity(0.55), in: Circle()).padding(9)
                        .accessibilityHidden(true)
                }
            }
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovered)
            .task(id: playlist) {
                guard playlist.kind == "local", playlist.coverURL == nil else { return }
                let db = model.database, id = playlist.id
                let urls = await Task.detached(priority: .utility) { try? db.playlistArtwork(id) }.value
                if !Task.isCancelled { covers = urls ?? [] }
            }
    }
}

struct DiscoveryCard: View {
    let tracks: [Track]
    let play: () -> Void
    @Environment(\.playbackColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: play) {
            VStack(spacing: 13) {
                ZStack {
                    ForEach(Array(tracks.prefix(3).enumerated().reversed()), id: \.element.id) { index, track in
                        let step: CGFloat = index == 0 ? 0 : index == 1 ? -1 : 1
                        Artwork(url: track.coverURL, radius: 9, seed: track.id)
                            .frame(width: 88, height: 88)
                            .shadow(color: .black.opacity(0.18), radius: 6, y: 4)
                            .rotationEffect(.degrees(Double(step) * 12))
                            .offset(x: step * (hovered && !reduceMotion ? 46 : 38), y: index == 0 ? 0 : 5)
                            .accessibilityHidden(true)
                    }
                }.frame(height: 110)
                Label("随机发现", systemImage: "shuffle").font(.headline)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.selection, in: RoundedRectangle(cornerRadius: 20))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: hovered)
            .help("从曲库随机挑选并播放一组歌曲")
    }
}

struct ResumeStrip<Actions: View>: View {
    let actions: (Track) -> Actions
    let tracks: [Track]
    let positions: [String: Double]
    let width: CGFloat
    let play: (Track) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
                ForEach(tracks) { track in
                    ResumeCard(track: track, position: positions[track.id] ?? 0) { play(track) }
                        .frame(width: min(272, max(180, width)))
                        .contextMenu { actions(track) }
                }
            }
            .padding(.bottom, 5)
            .background { OverlayScroller() }
        }
        .frame(height: 96)
    }
}

private struct ResumeCard: View {
    let track: Track
    let position: Double
    let play: () -> Void
    @Environment(\.playbackColors) private var colors
    @State private var hovered = false

    var body: some View {
        Button(action: play) {
            HStack(spacing: 10) {
                Artwork(url: track.coverURL, radius: 8, seed: track.id, thumbnail: true)
                    .frame(width: 58, height: 58)
                    .overlay {
                        if hovered {
                            Image(systemName: "play.fill").font(.callout.bold()).foregroundStyle(.white)
                                .frame(width: 32, height: 32).background(.black.opacity(0.68), in: Circle())
                        }
                    }
                    .accessibilityHidden(true)
                details
            }
            .padding(.horizontal, 10).frame(height: 80)
            .background(hovered ? colors.selection : colors.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("\(track.title)\n从 \(MD.time(elapsed)) 继续播放")
        .accessibilityLabel("继续收听 \(track.title)")
        .accessibilityValue("已播放 \(percent)，剩余 \(remaining)")
    }

    private var elapsed: Double { min(max(position, 0), track.duration) }
    private var progress: Double { track.duration > 0 ? elapsed / track.duration : 0 }
    private var percent: String { "\(Int(progress * 100))%" }
    private var remaining: String { MD.time((track.duration - elapsed).rounded(.up)) }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(track.title).font(.callout.weight(.medium)).lineLimit(2)
            ProgressView(value: progress, total: 1.0)
                .progressViewStyle(.linear).tint(colors.accent).controlSize(.small)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(percent)
                Spacer(minLength: 2)
                Text("剩余 \(remaining)")
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Observe only gestures inside this window. A horizontal shelf or text editor keeps its own events.
struct BrowserBackGesture: NSViewRepresentable {
    let enabled: Bool
    let back: () -> Void

    final class Region: NSView {
        var back: (() -> Void)?
        private var monitor: Any?
        private var distance: CGFloat?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.swipe, .scrollWheel]) { [weak self] event in
                self?.observe(event)
                return event
            }
        }

        private func observe(_ event: NSEvent) {
            guard let back, let window, event.window === window, window.isKeyWindow,
                  !(window.firstResponder is NSTextView), window.attachedSheet == nil else {
                distance = nil
                return
            }
            if event.type == .swipe || event.phase.contains(.began) {
                distance = nil
                let point = convert(event.locationInWindow, from: nil)
                guard bounds.contains(point) else { return }
                var ancestor = window.contentView?.hitTest(event.locationInWindow)
                while let view = ancestor {
                    if let scroll = view as? NSScrollView,
                       (scroll.documentView?.bounds.width ?? 0) > scroll.contentSize.width + 2 { return }
                    ancestor = view.superview
                }
                if event.type == .swipe {
                    if event.deltaX > 0 && abs(event.deltaY) < event.deltaX { back() }
                    return
                }
                if point.x < 48 { distance = 0 }
            }
            guard let previous = distance, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.cancelled) || abs(event.scrollingDeltaY) > max(4, abs(event.scrollingDeltaX)) {
                distance = nil
            } else if event.phase.contains(.ended) {
                distance = nil
                if previous > 80 { back() }
            } else {
                distance = max(0, previous + event.scrollingDeltaX)
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            distance = nil
        }
    }

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) { view.back = enabled ? back : nil }
    static func dismantleNSView(_ view: Region, coordinator: ()) { view.stop() }
}
