import SwiftUI
import AVFoundation

@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()

    private let cache = NSCache<NSString, UIImage>()

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    func cached(_ song: Song) -> UIImage? {
        cache.object(forKey: song.id as NSString)
    }

    func image(for song: Song) async -> UIImage? {
        if let hit = cache.object(forKey: song.id as NSString) { return hit }

        var image: UIImage?

        // 1) Artwork file referenced by the manifest.
        if let artwork = song.artworkFile {
            let url = documentsURL.appendingPathComponent(artwork)
            if let data = try? Data(contentsOf: url) { image = UIImage(data: data) }
        }

        // 2) Embedded cover art in the audio file.
        if image == nil {
            let asset = AVURLAsset(url: song.url)
            if let items = try? await asset.load(.commonMetadata) {
                for item in items where item.commonKey == .commonKeyArtwork {
                    if let data = try? await item.load(.dataValue), let img = UIImage(data: data) {
                        image = img
                        break
                    }
                }
            }
        }

        if let image { cache.setObject(image, forKey: song.id as NSString) }
        return image
    }
}

/// Square artwork with a graceful placeholder, loaded off the main thread.
struct Artwork: View {
    let song: Song?
    var cornerRadius: CGFloat = 6

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(LinearGradient(
                        colors: [Color(white: 0.22), Color(white: 0.12)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.35))
                    )
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: song?.id) {
            image = nil
            guard let song else { return }
            if let hit = ArtworkLoader.shared.cached(song) { image = hit; return }
            image = await ArtworkLoader.shared.image(for: song)
        }
    }
}
