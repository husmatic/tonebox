import Foundation
import AVFoundation

// MARK: - Core model

struct Song: Identifiable, Hashable {
    let id: String          // stable id = path relative to Documents
    let url: URL
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var trackNumber: Int?
    var duration: Double
    var artworkFile: String?   // optional artwork path (relative to Documents), from the manifest

    static func == (lhs: Song, rhs: Song) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct Album: Identifiable {
    let id: String
    var title: String
    var artist: String
    var songs: [Song]
    var representative: Song? { songs.first }
}

// MARK: - library.json manifest (written by the Windows importer)

private struct Manifest: Decodable {
    var version: Int?
    var songs: [String: ManifestSong]
}

private struct ManifestSong: Decodable {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var track: Int?
    var disc: Int?
    var duration: Double?
    var artwork: String?
}

// MARK: - Library

@MainActor
final class MusicLibrary: ObservableObject {
    @Published private(set) var songs: [Song] = []
    @Published private(set) var isScanning = false

    private let audioExtensions: Set<String> =
        ["mp3", "m4a", "aac", "alac", "wav", "aiff", "aif", "caf", "flac"]

    var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    // Songs flat, sorted by title (the "Library" tab look).
    var songsByTitle: [Song] {
        songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var albums: [Album] {
        let groups = Dictionary(grouping: songs) { $0.album }
        return groups.map { name, list in
            let ordered = list.sorted {
                ($0.trackNumber ?? Int.max, $0.title) < ($1.trackNumber ?? Int.max, $1.title)
            }
            let artist = mostCommon(ordered.map { $0.albumArtist.isEmpty ? $0.artist : $0.albumArtist })
            return Album(id: name, title: name, artist: artist, songs: ordered)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var artists: [String] {
        Set(songs.map { $0.artist }).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func songs(forArtist artist: String) -> [Song] {
        songs.filter { $0.artist == artist }
            .sorted { ($0.album, $0.trackNumber ?? 0) < ($1.album, $1.trackNumber ?? 0) }
    }

    func scan() async {
        isScanning = true
        defer { isScanning = false }

        let docs = documentsURL
        let manifest = loadManifest(in: docs)
        let fm = FileManager.default

        var urls: [URL] = []
        if let enumerator = fm.enumerator(
            at: docs,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator
            where audioExtensions.contains(url.pathExtension.lowercased()) {
                urls.append(url)
            }
        }

        var result: [Song] = []
        result.reserveCapacity(urls.count)

        for url in urls {
            let rel = Self.relativePath(of: url, base: docs)
            if let m = manifest[rel] {
                result.append(Song(
                    id: rel,
                    url: url,
                    title: m.title ?? Self.titleFromFilename(url),
                    artist: m.artist ?? "Unknown Artist",
                    album: m.album ?? "Unknown Album",
                    albumArtist: m.albumArtist ?? m.artist ?? "",
                    trackNumber: m.track,
                    duration: m.duration ?? 0,
                    artworkFile: m.artwork
                ))
            } else {
                let meta = await Self.readMetadata(url: url)
                result.append(Song(
                    id: rel,
                    url: url,
                    title: meta.title ?? Self.titleFromFilename(url),
                    artist: meta.artist ?? "Unknown Artist",
                    album: meta.album ?? "Unknown Album",
                    albumArtist: meta.albumArtist ?? meta.artist ?? "",
                    trackNumber: meta.track,
                    duration: meta.duration,
                    artworkFile: nil
                ))
            }
        }

        songs = result
    }

    // MARK: Helpers

    private func mostCommon(_ values: [String]) -> String {
        let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { $0.value < $1.value }?.key ?? "Unknown Artist"
    }

    private func loadManifest(in docs: URL) -> [String: ManifestSong] {
        let url = docs.appendingPathComponent("library.json")
        guard
            let data = try? Data(contentsOf: url),
            let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        else { return [:] }
        return manifest.songs
    }

    private static func relativePath(of url: URL, base: URL) -> String {
        let basePath = base.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(basePath) {
            return String(path.dropFirst(basePath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return url.lastPathComponent
    }

    private static func titleFromFilename(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    struct Meta {
        var title: String?
        var artist: String?
        var album: String?
        var albumArtist: String?
        var track: Int?
        var duration: Double = 0
    }

    static func readMetadata(url: URL) async -> Meta {
        let asset = AVURLAsset(url: url)
        var meta = Meta()

        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite { meta.duration = seconds }
        }

        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let v = try? await item.load(.stringValue) { meta.title = v }
                case .commonKeyArtist:
                    if let v = try? await item.load(.stringValue) { meta.artist = v }
                case .commonKeyAlbumName:
                    if let v = try? await item.load(.stringValue) { meta.album = v }
                default:
                    break
                }
            }
        }
        return meta
    }
}
