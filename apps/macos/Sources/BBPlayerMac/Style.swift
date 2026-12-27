import AppKit
import ImageIO
import SwiftUI

enum MD {
    static let accent = Color(red: 0.88, green: 0.65, blue: 0.35)

    static func controlAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? accent : Color(red: 0.46, green: 0.29, blue: 0.10)
    }
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.11, green: 0.105, blue: 0.10) : Color(red: 0.969, green: 0.957, blue: 0.938)
    }
    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.16, green: 0.151, blue: 0.14) : Color(red: 0.923, green: 0.902, blue: 0.871)
    }
    static func container(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.25, green: 0.20, blue: 0.15) : Color(red: 0.93, green: 0.854, blue: 0.737)
    }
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
    private let cache = NSCache<NSURL, NSImage>()
    init() { cache.totalCostLimit = 24 * 1024 * 1024 }
    func image(_ url: URL) async throws -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let data: Data
        if url.isFileURL { data = try Data(contentsOf: url) }
        else { let result = try await URLSession.shared.data(from: url); guard let response = result.1 as? HTTPURLResponse, response.statusCode == 200 else { return nil }; data = result.0 }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let result = NSImage(cgImage: image, size: .zero); cache.setObject(result, forKey: url as NSURL, cost: image.bytesPerRow * image.height); return result
    }
}
struct Artwork: View {
    var url: URL?
    var radius: CGFloat = 12
    @State private var image: NSImage?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        // Let the slot determine layout, even when the image is wider than its frame.
        MD.surface(scheme)
            .overlay {
                if let image { Image(nsImage: image).resizable().scaledToFill() }
                else { Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary) }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .contentShape(Rectangle())
            .task(id: url) {
                image = nil
                guard let url else { return }
                let loaded = try? await ArtworkLoader.shared.image(url)
                if !Task.isCancelled { image = loaded }
            }
    }
}
struct MDButtonStyle: ButtonStyle {
    @Environment(\.playbackColors) private var colors
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 12).padding(.vertical, 7)
            .background(prominent ? colors.accent.opacity(configuration.isPressed ? 0.7 : 1) : colors.selection.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 7))
            .foregroundStyle(prominent ? colors.ink : Color.primary)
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
    var action: () -> Void
    @Environment(\.playbackColors) private var colors
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: large ? 29 : 17, weight: .semibold))
                .frame(width: large ? 48 : 34, height: large ? 48 : 34)
                .foregroundStyle(prominent ? colors.ink : active ? colors.accent : .primary)
                .background(prominent ? colors.accent : large || active ? colors.selection : .clear, in: Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct PlaybackColors: Equatable {
    var hue = 0.078
    var dark = false
    var accent: Color { Color(hue: hue, saturation: dark ? 0.43 : 0.76, brightness: dark ? 1 : 0.44) }
    var ink: Color { dark ? .black : .white }
    var backdrop: Color { Color(hue: hue, saturation: dark ? 0.20 : 0.045, brightness: dark ? 0.13 : 0.99) }
    var surface: Color { Color(hue: hue, saturation: dark ? 0.24 : 0.09, brightness: dark ? 0.21 : 0.97) }
    var selection: Color { accent.opacity(dark ? 0.21 : 0.13) }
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
