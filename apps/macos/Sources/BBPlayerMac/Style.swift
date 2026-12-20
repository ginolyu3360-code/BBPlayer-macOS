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
        ZStack {
            MD.surface(scheme)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary) }
        }.clipped().clipShape(RoundedRectangle(cornerRadius: radius))
            .task(id: url) {
                image = nil
                guard let url else { return }
                let loaded = try? await ArtworkLoader.shared.image(url)
                if !Task.isCancelled { image = loaded }
            }
    }
}
struct MDButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 12).padding(.vertical, 7)
            .background(prominent ? MD.accent.opacity(configuration.isPressed ? 0.7 : 1) : MD.container(scheme).opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 7))
            .foregroundStyle(prominent ? Color.black : Color.primary)
    }
}
struct CircleControl: View {
    var symbol: String
    var label: String
    var large = false
    var active = false
    var prominent = false
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: large ? 29 : 17, weight: .semibold))
                .frame(width: large ? 48 : 34, height: large ? 48 : 34)
                .foregroundStyle(prominent ? Color.black : active ? MD.controlAccent(scheme) : .primary)
                .background(prominent ? MD.accent : large || active ? MD.container(scheme) : .clear, in: Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
