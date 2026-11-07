import SwiftUI
import AVFoundation
import CoreImage

@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let colorCache = NSCache<NSString, UIColor>()
    private var misses = Set<String>()   // songs known to have no artwork
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Songs of one album share artwork; key by the manifest artwork file when there is one.
    private func key(_ song: Song) -> NSString {
        (song.artworkFile ?? song.id) as NSString
    }

    func cached(_ song: Song) -> UIImage? {
        cache.object(forKey: key(song))
    }

    func image(for song: Song) async -> UIImage? {
        let k = key(song)
        if let hit = cache.object(forKey: k) { return hit }
        if misses.contains(k as String) { return nil }

        var image: UIImage?

        // 1) Artwork file referenced by the manifest.
        if let artwork = song.artworkFile {
            let url = documentsURL.appendingPathComponent(artwork)
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return UIImage(data: data)?.preparingForDisplay()
            }.value
        }

        // 2) Embedded cover art in the audio file.
        if image == nil {
            let asset = AVURLAsset(url: song.url)
            if let items = try? await asset.load(.commonMetadata) {
                for item in items where item.commonKey == .commonKeyArtwork {
                    if let data = try? await item.load(.dataValue), let img = UIImage(data: data) {
                        image = img.preparingForDisplay() ?? img
                        break
                    }
                }
            }
        }

        if let image { cache.setObject(image, forKey: k) } else { misses.insert(k as String) }
        return image
    }

    /// A darkened average colour of the artwork, for the Now Playing background.
    func backgroundColor(for song: Song) async -> UIColor? {
        let k = key(song)
        if let hit = colorCache.object(forKey: k) { return hit }
        guard let image = await image(for: song), let ci = CIImage(image: image) else { return nil }

        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: ci,
            kCIInputExtentKey: CIVector(cgRect: ci.extent),
        ])
        guard let output = filter?.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        ciContext.render(output, toBitmap: &px, rowBytes: 4,
                         bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                         format: .RGBA8, colorSpace: nil)
        let base = UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255,
                           blue: CGFloat(px[2]) / 255, alpha: 1)

        // Keep the hue, but clamp brightness so white text always reads well.
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let color = UIColor(hue: h, saturation: min(s * 1.1, 0.85), brightness: min(max(b * 0.75, 0.18), 0.45), alpha: 1)
        colorCache.setObject(color, forKey: k)
        return color
    }
}

/// Square artwork with a graceful placeholder, loaded off the main thread.
struct Artwork: View {
    let song: Song?
    var cornerRadius: CGFloat = 6
    var placeholderSymbol = Theme.drumSymbol

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ArtworkPlaceholder(symbol: placeholderSymbol)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: song?.id) {
            guard let song else { image = nil; return }
            if let hit = ArtworkLoader.shared.cached(song) { image = hit; return }
            image = nil
            image = await ArtworkLoader.shared.image(for: song)
        }
    }
}

struct ArtworkPlaceholder: View {
    var symbol = Theme.drumSymbol
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark  // dark mode: palette yellow on near-black, like the dark app icon
        Rectangle()
            .fill(LinearGradient(
                colors: dark ? [Color(white: 0.14), Color(white: 0.05)] : [Color(white: 0.42), Color(white: 0.28)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                GeometryReader { geo in
                    SymbolImage(name: symbol, size: max(geo.size.width * 0.32, 12), weight: .medium)
                        .foregroundStyle(dark ? Theme.accent.opacity(0.9) : Color.white.opacity(0.55))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            )
    }
}

/// Playlist cover: a 2×2 mosaic of its first albums (or a single cover / placeholder).
struct PlaylistArtwork: View {
    let playlist: Playlist
    var cornerRadius: CGFloat = 8

    private var covers: [Song] {
        var seen = Set<String>()
        return playlist.songs.filter { seen.insert($0.albumKey).inserted }.prefix(4).map { $0 }
    }

    var body: some View {
        Group {
            if covers.count >= 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { tile(covers[0]); tile(covers[1]) }
                    HStack(spacing: 0) { tile(covers[2]); tile(covers[3]) }
                }
            } else if let first = covers.first {
                Artwork(song: first, cornerRadius: 0)
            } else {
                ArtworkPlaceholder(symbol: Theme.ensembleSymbol)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func tile(_ song: Song) -> some View {
        Artwork(song: song, cornerRadius: 0)
    }
}
