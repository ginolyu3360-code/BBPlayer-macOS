import AppKit
import ImageIO
import SwiftUI

enum MD {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.42, green: 0.85, blue: 0.80, alpha: 1)
            : NSColor(red: 0.03, green: 0.42, blue: 0.40, alpha: 1)
    })
    static func time(_ value: Double) -> String { guard value.isFinite else { return "0:00" }; let seconds = max(0, Int(value)); return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60) : String(format: "%d:%02d", seconds / 60, seconds % 60) }
}
extension Color {
    init(hex: String?, fallback: Color = MD.accent) {
        guard let hex, let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { self = fallback; return }
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}
actor ArtworkLoader {
    static let shared = ArtworkLoader()
    // NSCache supports concurrent reads. Cached images are never mutated.
    private nonisolated(unsafe) let cache = NSCache<NSURL, NSImage>()
    private nonisolated(unsafe) let thumbnails = NSCache<NSURL, NSImage>()

    nonisolated func cachedThumbnail(_ url: URL) -> NSImage? {
        let key = url as NSURL
        return thumbnails.object(forKey: key) ?? cache.object(forKey: key)
    }
    nonisolated func cachedImage(_ url: URL, thumbnail: Bool) -> NSImage? {
        thumbnail ? cachedThumbnail(url) : cache.object(forKey: url as NSURL)
    }

    private var requests: [URL: Task<Data?, Error>] = [:]

    init() {
        cache.totalCostLimit = 24 * 1024 * 1024
        thumbnails.totalCostLimit = 6 * 1024 * 1024
    }

    func image(_ url: URL, thumbnail: Bool = false) async throws -> NSImage? {
        try Task.checkCancellation()
        let key = url as NSURL
        let target = thumbnail ? thumbnails : cache
        if let cached = target.object(forKey: key) ?? cache.object(forKey: key) { return cached }
        // Concurrent artwork, backdrop and tint views share a single transfer.
        let data = try await bytes(for: url)
        try Task.checkCancellation()
        if let cached = target.object(forKey: key) { return cached }
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: thumbnail ? 128 : 640,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        let result = NSImage(cgImage: image, size: .zero)
        target.setObject(result, forKey: key, cost: image.bytesPerRow * image.height)
        return result
    }

    private func bytes(for url: URL) async throws -> Data? {
        if let active = requests[url] { return try await active.value }
        let request = Task<Data?, Error> {
            if url.isFileURL { return try Data(contentsOf: url, options: .mappedIfSafe) }
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
        requests[url] = request
        defer { requests[url] = nil }
        return try await request.value
    }
}
struct Artwork: View {
    var url: URL?
    var radius: CGFloat = 12
    var seed: String? = nil
    var thumbnail = false
    private struct Request: Equatable {
        let url: URL?
        let thumbnail: Bool
    }
    private var request: Request { Request(url: url, thumbnail: thumbnail) }
    @State private var loaded: (request: Request, image: NSImage)?
    private var image: NSImage? {
        guard let url else { return nil }
        if loaded?.request == request { return loaded?.image }
        return ArtworkLoader.shared.cachedImage(url, thumbnail: thumbnail)
    }
    @Environment(\.playbackColors) private var colors
    var body: some View {
        // Let the slot determine layout, even when the image is wider than its frame.
        colors.surface
            .overlay {
                if let image { Image(nsImage: image).resizable().scaledToFill() }
                else if let seed {
                    let key = seed.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }
                    let tint = Color(hue: Double(key) / 360, saturation: 0.42, brightness: 0.78)
                    LinearGradient(colors: [tint.opacity(0.72), colors.accent.opacity(0.20)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            Image(systemName: "opticaldisc.fill")
                                .resizable().scaledToFit().padding(10)
                                .foregroundStyle(.white.opacity(0.48))
                        }
                } else { Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary) }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .contentShape(Rectangle())
            .task(id: request) {
                guard loaded?.request != request else { return }
                loaded = nil
                guard let url else { return }
                if let hit = ArtworkLoader.shared.cachedImage(url, thumbnail: thumbnail) {
                    loaded = (request, hit)
                    return
                }
                let loaded = try? await ArtworkLoader.shared.image(url, thumbnail: thumbnail)
                if !Task.isCancelled, let loaded { self.loaded = (request, loaded) }
            }
    }
}
private struct ControlHover: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func body(content: Content) -> some View {
        content
            .overlay(Capsule().fill(.primary.opacity(enabled && hovered ? 0.08 : 0)).allowsHitTesting(false))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
            .onHover { hovered = $0 }
    }
}

struct MDButtonStyle: ButtonStyle {
    @Environment(\.playbackColors) private var colors
    @Environment(\.isEnabled) private var enabled
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 13).frame(minHeight: 30)
            .foregroundStyle(prominent ? colors.ink : colors.accent)
            .background(prominent ? colors.accent : colors.selection, in: Capsule())
            .contentShape(Capsule())
            .modifier(ControlHover())
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.45)
    }
}

struct MusicSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $text).textFieldStyle(.plain).focused($focused)
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("清除输入")
            }
        }.searchSurface(focused: focused)
    }
}

extension View {
    func searchSurface(focused: Bool) -> some View {
        padding(.horizontal, 12).frame(minHeight: 34)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(.tint.opacity(focused ? 0.72 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
    }
}

// Attach inside the document so only its own native scroller is affected.
struct OverlayScroller: NSViewRepresentable {
    final class Anchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let scroll = enclosingScrollView else { return }
            scroll.scrollerStyle = NSScroller.preferredScrollerStyle
            scroll.autohidesScrollers = scroll.scrollerStyle == .overlay
            scroll.horizontalScroller?.controlSize = .small
            scroll.verticalScroller?.controlSize = .small
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
}

struct MusicScrollView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView { content().background { OverlayScroller() } }
    }
}

struct ActionMenu<Content: View>: View {
    var title = "更多操作"
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu(content: content) {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
                .modifier(ControlHover())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(title).help(title)
    }
}

struct ToolIcon: View {
    let symbol: String
    @State private var hovered = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 28, height: 28)
            .background(.primary.opacity(hovered ? 0.09 : 0), in: Circle())
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

struct CircleControl: View {
    var symbol: String
    var label: String
    var large = false
    var active = false
    var prominent = false
    var helpText: String? = nil
    var action: () -> Void
    @Environment(\.playbackColors) private var colors
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: large ? 29 : 17, weight: .semibold))
                .frame(width: large ? 48 : 34, height: large ? 48 : 34)
                .foregroundStyle(prominent ? colors.ink : active ? colors.accent : .primary)
                .background(prominent ? colors.accent : large || active ? colors.selection : .clear, in: Circle())
                .contentShape(Circle()).modifier(ControlHover())
        }.buttonStyle(.plain).help(helpText ?? label).accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct PlaybackColors: Equatable {
    var hue = 0.49
    var dark = false
    var accent: Color {
        let angle = hue.isFinite ? hue - floor(hue) : 0.49
        // Keep emphasis readable for both yellow-green and deep blue artwork.
        let phase = angle * 6
        let x = 1 - abs(phase.truncatingRemainder(dividingBy: 2) - 1)
        let channels: (Double, Double, Double)
        switch Int(phase) {
        case 0: channels = (1, x, 0)
        case 1: channels = (x, 1, 0)
        case 2: channels = (0, 1, x)
        case 3: channels = (0, x, 1)
        case 4: channels = (x, 0, 1)
        default: channels = (1, 0, x)
        }
        let intensity = channels.0 * 0.213 + channels.1 * 0.715 + channels.2 * 0.072
        let value = dark ? 0.95 - 0.05 * intensity : 0.67 - 0.27 * intensity
        return Color(hue: angle, saturation: dark ? 0.34 + 0.14 * intensity : 0.74, brightness: value)
    }
    var ink: Color { dark ? .black : .white }
    var tinted = false
    var backdrop: Color {
        if tinted, hue.isFinite {
            return Color(hue: hue - floor(hue), saturation: dark ? 0.21 : 0.045, brightness: dark ? 0.14 : 0.99)
        }
        return dark ? Color(white: 0.105) : Color(white: 0.985)
    }
    var surface: Color { dark ? Color(white: 0.16) : Color(white: 0.945) }
    var selection: Color { accent.opacity(dark ? 0.19 : 0.11) }
}

extension EnvironmentValues {
    @Entry var playbackColors = PlaybackColors()
}

extension ArtworkLoader {
    func hue(for url: URL) async throws -> Double? {
        guard let artwork = try await image(url),
              let image = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // Weight chromatic midtones more strongly than borders and highlights.
        let size = 32
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        var weights = [Double](repeating: 0, count: 36)
        for offset in stride(from: 0, to: size * size * 4, by: 4) where bytes[offset + 3] > 200 {
            let color = NSColor(srgbRed: CGFloat(bytes[offset]) / 255, green: CGFloat(bytes[offset + 1]) / 255,
                                blue: CGFloat(bytes[offset + 2]) / 255, alpha: 1)
            guard color.saturationComponent > 0.08, color.brightnessComponent > 0.12 else { continue }
            weights[Int(color.hueComponent * 36) % 36] += color.saturationComponent * color.brightnessComponent
        }
        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }), weights[best] > 0 else { return nil }
        return (Double(best) + 0.5) / 36
    }
}
