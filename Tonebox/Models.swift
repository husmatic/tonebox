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
    var discNumber: Int?
    var year: Int?
    var genre: String?
    var duration: Double
    var artworkFile: String?   // optional artwork path (relative to Documents), from the manifest
    var dateAdded: Date
    var artworkURL: URL? = nil // cover on the web, for songs streamed from Discover

    /// Streamed from the web (Discover) rather than a file in the library.
    var isRemote: Bool { !url.isFileURL }

    /// Groups songs into albums: album artist (or artist) + album title.
    var albumKey: String { (albumArtist.isEmpty ? artist : albumArtist) + "\u{1}" + album }

    static func == (lhs: Song, rhs: Song) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct Album: Identifiable, Hashable {
    let id: String
    var title: String
    var artist: String
    var songs: [Song]
    var year: Int?
    var genre: String?
    var dateAdded: Date
    var representative: Song? { songs.first }
    var totalDuration: Double { songs.reduce(0) { $0 + $1.duration } }

    static func == (lhs: Album, rhs: Album) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct Playlist: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var songs: [Song]
    var totalDuration: Double { songs.reduce(0) { $0 + $1.duration } }

    static func == (lhs: Playlist, rhs: Playlist) -> Bool { lhs.name == rhs.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

typealias PlaylistDef = (name: String, paths: [String])

// MARK: - library.json manifest (written by the Windows importer, edited by this app)
// Keep in sync with IphoneImport.Core/Music/LibraryManifest.cs.

private struct Manifest: Decodable {
    var version: Int?
    var songs: [String: ManifestSong]?
    var playlists: [ManifestPlaylist]?
}

private struct ManifestSong: Decodable {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var track: Int?
    var disc: Int?
    var year: Int?
    var genre: String?
    var duration: Double?
    var artwork: String?
    var added: String?
    var source: String?   // where this app got it, e.g. "ytmusic:<videoId>" for a Discover download
}

private struct ManifestPlaylist: Decodable {
    var name: String
    var songs: [String]?
}

// MARK: - Library

@MainActor
final class MusicLibrary: ObservableObject {
    @Published private(set) var songs: [Song] = []
    @Published private(set) var playlistDefs: [PlaylistDef] = []
    @Published private(set) var isScanning = false
    @Published private(set) var hasScanned = false
    @Published private(set) var lastError: String?
    /// YouTube video ids already saved to the library (from downloads listed in library.json), so
    /// Discover can show them as "In Library" and not download them twice.
    @Published private(set) var savedVideoIds: Set<String> = []

    /// Whether a Discover song (by its YouTube video id) is already saved in the library.
    func isSaved(videoId: String) -> Bool { savedVideoIds.contains(videoId) }

    nonisolated static let audioExtensions: Set<String> =
        ["mp3", "m4a", "m4b", "aac", "alac", "wav", "aiff", "aif", "caf", "flac"]

    /// Tag cache for files without a manifest entry: path -> (modified, size, song).
    private var tagCache: [String: (Date, Int, Song)] = [:]

    nonisolated static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    var documentsURL: URL { Self.documentsURL }
    private var manifestURL: URL { documentsURL.appendingPathComponent("library.json") }

    // MARK: Derived collections

    var songsByTitle: [Song] {
        songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var albums: [Album] {
        Dictionary(grouping: songs) { $0.albumKey }
            .map { key, list in makeAlbum(id: key, songs: list) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var recentlyAddedAlbums: [Album] {
        albums.sorted { $0.dateAdded > $1.dateAdded }
    }

    var artists: [String] {
        Set(songs.map { $0.albumArtist.isEmpty ? $0.artist : $0.albumArtist })
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var playlists: [Playlist] {
        let byId = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return playlistDefs.map { def in
            Playlist(name: def.name, songs: def.paths.compactMap { byId[$0] })
        }
    }

    func playlist(named name: String) -> Playlist? { playlists.first { $0.name == name } }

    func songs(forArtist artist: String) -> [Song] {
        songs.filter { $0.artist == artist || $0.albumArtist == artist }
            .sorted {
                ($0.album, $0.discNumber ?? 1, $0.trackNumber ?? 0) < ($1.album, $1.discNumber ?? 1, $1.trackNumber ?? 0)
            }
    }

    func albums(forArtist artist: String) -> [Album] {
        let list = songs(forArtist: artist)
        return Dictionary(grouping: list) { $0.albumKey }
            .map { key, list in makeAlbum(id: key, songs: list) }
            .sorted { ($0.year ?? 0, $0.title) > ($1.year ?? 0, $1.title) }
    }

    func album(for song: Song) -> Album? { album(id: song.albumKey) }

    func album(id: String) -> Album? {
        let list = songs.filter { $0.albumKey == id }
        return list.isEmpty ? nil : makeAlbum(id: id, songs: list)
    }

    var genres: [String] {
        Set(songs.compactMap { $0.genre }).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func songs(forGenre genre: String) -> [Song] {
        songs.filter { $0.genre == genre }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func makeAlbum(id: String, songs list: [Song]) -> Album {
        let ordered = list.sorted {
            ($0.discNumber ?? 1, $0.trackNumber ?? Int.max, $0.title)
                < ($1.discNumber ?? 1, $1.trackNumber ?? Int.max, $1.title)
        }
        let first = ordered[0]
        let artist = first.albumArtist.isEmpty ? mostCommon(ordered.map { $0.artist }) : first.albumArtist
        return Album(
            id: id,
            title: first.album,
            artist: artist,
            songs: ordered,
            year: ordered.compactMap { $0.year }.max(),
            genre: ordered.compactMap { $0.genre }.first,
            dateAdded: ordered.map { $0.dateAdded }.max() ?? .distantPast)
    }

    // MARK: Scanning

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        defer {
            isScanning = false
            hasScanned = true
        }

        let docs = documentsURL
        let manifest = loadManifest()
        let manifestSongs = manifest?.songs ?? [:]
        let files = await Task.detached(priority: .userInitiated) { MusicLibrary.enumerateAudio(in: docs) }.value

        var result: [Song] = []
        result.reserveCapacity(files.count)
        var newCache: [String: (Date, Int, Song)] = [:]
        let iso = ISO8601DateFormatter()

        for file in files {
            let rel = file.relativePath
            if let m = manifestSongs[rel] {
                let artist = m.artist ?? "Unknown Artist"
                result.append(Song(
                    id: rel,
                    url: file.url,
                    title: m.title ?? Self.titleFromFilename(file.url),
                    artist: artist,
                    album: m.album ?? "Unknown Album",
                    albumArtist: m.albumArtist ?? artist,
                    trackNumber: m.track,
                    discNumber: m.disc,
                    year: m.year,
                    genre: m.genre,
                    duration: m.duration ?? 0,
                    artworkFile: m.artwork,
                    dateAdded: m.added.flatMap { iso.date(from: $0) } ?? file.created))
            } else if let hit = tagCache[rel], hit.0 == file.modified, hit.1 == file.size {
                result.append(hit.2)
                newCache[rel] = hit
            } else {
                let meta = await Self.readMetadata(url: file.url)
                let artist = meta.artist ?? "Unknown Artist"
                let song = Song(
                    id: rel,
                    url: file.url,
                    title: meta.title ?? Self.titleFromFilename(file.url),
                    artist: artist,
                    album: meta.album ?? "Unknown Album",
                    albumArtist: meta.albumArtist ?? artist,
                    trackNumber: meta.track,
                    discNumber: meta.disc,
                    year: meta.year,
                    genre: meta.genre,
                    duration: meta.duration,
                    artworkFile: nil,
                    dateAdded: file.created)
                result.append(song)
                newCache[rel] = (file.modified, file.size, song)
            }
        }

        tagCache = newCache
        songs = result
        savedVideoIds = Set(manifestSongs.values.compactMap { (song) -> String? in
            guard let s = song.source, s.hasPrefix("ytmusic:") else { return nil }
            return String(s.dropFirst("ytmusic:".count))
        })
        playlistDefs = (manifest?.playlists ?? []).map { pl -> PlaylistDef in
            (name: pl.name, paths: pl.songs ?? [])
        }
    }

    struct AudioFile: Sendable {
        let url: URL
        let relativePath: String
        let created: Date
        let modified: Date
        let size: Int
    }

    nonisolated static func enumerateAudio(in docs: URL) -> [AudioFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey]
        guard let e = FileManager.default.enumerator(at: docs, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var out: [AudioFile] = []
        for case let url as URL in e where audioExtensions.contains(url.pathExtension.lowercased()) {
            let v = try? url.resourceValues(forKeys: Set(keys))
            if v?.isRegularFile == false { continue }
            out.append(AudioFile(
                url: url,
                relativePath: relativePath(of: url, base: docs),
                created: v?.creationDate ?? .distantPast,
                modified: v?.contentModificationDate ?? .distantPast,
                size: v?.fileSize ?? 0))
        }
        return out
    }

    private func loadManifest() -> Manifest? {
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    // MARK: Editing (keeps library.json in sync so the PC importer sees the same library)

    /// Deletes songs from the phone: files, manifest entries and playlist references.
    func delete(_ victims: [Song]) {
        let ids = Set(victims.map { $0.id })
        let fm = FileManager.default
        for song in victims {
            try? fm.removeItem(at: song.url)
            removeEmptyParents(of: song.url)
        }
        mutateManifest { root in
            var manifestSongs = root["songs"] as? [String: Any] ?? [:]
            for id in ids { manifestSongs.removeValue(forKey: id) }
            root["songs"] = manifestSongs
            let lists = root["playlists"] as? [[String: Any]] ?? []
            root["playlists"] = lists.compactMap { (pl: [String: Any]) -> [String: Any]? in
                var pl = pl
                let before = pl["songs"] as? [String] ?? []
                let after = before.filter { !ids.contains($0) }
                if !before.isEmpty && after.isEmpty { return nil } // emptied by this delete
                pl["songs"] = after
                return pl
            }
        }
        songs.removeAll { ids.contains($0.id) }
        playlistDefs = playlistDefs.compactMap { (def: PlaylistDef) -> PlaylistDef? in
            let after = def.paths.filter { !ids.contains($0) }
            if !def.paths.isEmpty && after.isEmpty { return nil }
            return (name: def.name, paths: after)
        }
    }

    func addToPlaylist(_ rawName: String, songs added: [Song]) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let ids = added.map { $0.id }
        mutateManifest { root in
            var lists = root["playlists"] as? [[String: Any]] ?? []
            if let i = lists.firstIndex(where: { ($0["name"] as? String) == name }) {
                var existing = lists[i]["songs"] as? [String] ?? []
                for id in ids where !existing.contains(id) { existing.append(id) }
                lists[i]["songs"] = existing
            } else {
                lists.append(["name": name, "songs": ids])
            }
            root["playlists"] = lists
        }
        if let i = playlistDefs.firstIndex(where: { $0.name == name }) {
            var paths = playlistDefs[i].paths
            for id in ids where !paths.contains(id) { paths.append(id) }
            playlistDefs[i] = (name: name, paths: paths)
        } else {
            playlistDefs.append((name: name, paths: ids))
        }
    }

    func removeFromPlaylist(_ name: String, songIds: Set<String>) {
        mutateManifest { root in
            var lists = root["playlists"] as? [[String: Any]] ?? []
            if let i = lists.firstIndex(where: { ($0["name"] as? String) == name }) {
                lists[i]["songs"] = (lists[i]["songs"] as? [String] ?? []).filter { !songIds.contains($0) }
            }
            root["playlists"] = lists
        }
        if let i = playlistDefs.firstIndex(where: { $0.name == name }) {
            playlistDefs[i] = (name: name, paths: playlistDefs[i].paths.filter { !songIds.contains($0) })
        }
    }

    func deletePlaylist(_ name: String) {
        mutateManifest { root in
            let lists = root["playlists"] as? [[String: Any]] ?? []
            root["playlists"] = lists.filter { ($0["name"] as? String) != name }
        }
        playlistDefs.removeAll { $0.name == name }
    }

    /// Lists a song this app downloaded itself (Discover) in library.json, so its title, album and cover
    /// show here and in the PC importer, then rescans so it appears right away.
    func register(downloaded relativePath: String, entry: [String: Any]) async {
        mutateManifest { root in
            var manifestSongs = root["songs"] as? [String: Any] ?? [:]
            manifestSongs[relativePath] = entry
            root["songs"] = manifestSongs
        }
        // scan() does nothing while another scan is running; wait for that one, then scan again.
        var waited = 0
        while isScanning && waited < 100 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        await scan()
    }

    /// Lists several downloaded songs at once (an album or playlist), writing library.json once and
    /// rescanning once, then makes them appear.
    func registerBatch(_ entries: [(path: String, entry: [String: Any])]) async {
        guard !entries.isEmpty else { return }
        mutateManifest { root in
            var manifestSongs = root["songs"] as? [String: Any] ?? [:]
            for (path, entry) in entries { manifestSongs[path] = entry }
            root["songs"] = manifestSongs
        }
        var waited = 0
        while isScanning && waited < 100 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        await scan()
    }

    /// Read-modify-write of library.json as a loose dictionary, so fields this app doesn't know about
    /// (written by a newer importer) survive.
    private func mutateManifest(_ body: (inout [String: Any]) -> Void) {
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: manifestURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            root = obj
        }
        if root["version"] == nil { root["version"] = 2 }
        if root["songs"] == nil { root["songs"] = [String: Any]() }
        body(&root)
        do {
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: manifestURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Couldn't save library.json: \(error.localizedDescription)"
        }
    }

    private func removeEmptyParents(of url: URL) {
        let fm = FileManager.default
        let docs = documentsURL.standardizedFileURL.path
        var dir = url.deletingLastPathComponent().standardizedFileURL
        while dir.path.count > docs.count && dir.path.hasPrefix(docs) {
            guard let items = try? fm.contentsOfDirectory(atPath: dir.path),
                  items.allSatisfy({ $0.hasPrefix(".") }) else { break }
            try? fm.removeItem(at: dir)
            dir = dir.deletingLastPathComponent()
        }
    }

    // MARK: Helpers

    private func mostCommon(_ values: [String]) -> String {
        let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { $0.value < $1.value }?.key ?? "Unknown Artist"
    }

    nonisolated private static func relativePath(of url: URL, base: URL) -> String {
        let basePath = base.standardizedFileURL.resolvingSymlinksInPath().path
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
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
        var disc: Int?
        var year: Int?
        var genre: String?
        var duration: Double = 0
    }

    /// Reads tags straight from the file (used for songs dropped in without a manifest entry).
    static func readMetadata(url: URL) async -> Meta {
        let asset = AVURLAsset(url: url)
        var meta = Meta()

        if let duration = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite { meta.duration = seconds }
        }

        let items: [AVMetadataItem] = (try? await asset.load(.metadata)) ?? []
        for item in items {
            if let key = item.commonKey {
                switch key {
                case .commonKeyTitle:
                    if meta.title == nil { meta.title = await string(item) }
                case .commonKeyArtist:
                    if meta.artist == nil { meta.artist = await string(item) }
                case .commonKeyAlbumName:
                    if meta.album == nil { meta.album = await string(item) }
                case .commonKeyCreationDate:
                    if meta.year == nil, let s = await string(item) { meta.year = Int(s.prefix(4)) }
                default:
                    break
                }
            }
            guard let id = item.identifier else { continue }
            switch id {
            case .iTunesMetadataAlbumArtist, .id3MetadataBand:
                if meta.albumArtist == nil { meta.albumArtist = await string(item) }
            case .id3MetadataTrackNumber:
                if meta.track == nil, let s = await string(item) { meta.track = leadingInt(s) }
            case .id3MetadataPartOfASet:
                if meta.disc == nil, let s = await string(item) { meta.disc = leadingInt(s) }
            case .iTunesMetadataTrackNumber:
                if meta.track == nil { meta.track = await packedNumber(item) }
            case .iTunesMetadataDiscNumber:
                if meta.disc == nil { meta.disc = await packedNumber(item) }
            case .iTunesMetadataUserGenre, .id3MetadataContentType, .quickTimeMetadataGenre:
                if meta.genre == nil, let s = await string(item), !s.hasPrefix("(") { meta.genre = s }
            case .id3MetadataYear, .id3MetadataRecordingTime, .iTunesMetadataReleaseDate:
                if meta.year == nil, let s = await string(item) { meta.year = Int(s.prefix(4)) }
            default:
                break
            }
        }
        return meta
    }

    private static func string(_ item: AVMetadataItem) async -> String? {
        guard let s = try? await item.load(.stringValue) else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// "3/12" -> 3
    private static func leadingInt(_ s: String) -> Int? {
        guard let first = s.split(separator: "/").first,
              let n = Int(first.trimmingCharacters(in: .whitespaces)), n > 0 else { return nil }
        return n
    }

    /// iTunes 'trkn'/'disk' atoms: 2 pad bytes, then a big-endian UInt16 number, then the total.
    private static func packedNumber(_ item: AVMetadataItem) async -> Int? {
        if let n = try? await item.load(.numberValue), n.intValue > 0 { return n.intValue }
        guard let d = try? await item.load(.dataValue), d.count >= 4 else { return nil }
        let bytes = [UInt8](d)
        let v = Int(bytes[2]) << 8 | Int(bytes[3])
        return v > 0 ? v : nil
    }
}
