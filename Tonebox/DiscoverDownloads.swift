import Foundation
import Combine

/// Saves songs from Discover into the library: the audio file under `Artist/Album/`, its cover under
/// `Artwork/`, and an entry in library.json so the title, album and cover show here and in the PC importer.
/// The layout matches what the importer's push writes.
@MainActor
final class DiscoverDownloads: ObservableObject {
    enum State: Equatable {
        case idle, saving, saved, failed
    }

    @Published private(set) var busy: Set<String> = []     // ids of tracks being downloaded
    @Published private(set) var queued: Set<String> = []   // waiting their turn in a "Save All"
    @Published private(set) var failed: Set<String> = []
    /// Shown in an alert by the root view; set to nil to dismiss.
    @Published var lastError: String?

    /// A track counts as saved while its file is in the library, so deleting the song brings the button back.
    /// `libraryIDs` are the ids (paths) of the library's songs.
    func state(of track: RemoteTrack, libraryIDs: Set<String>) -> State {
        if busy.contains(track.id) || queued.contains(track.id) { return .saving }
        if libraryIDs.contains(Self.relativePath(for: track)) { return .saved }
        return failed.contains(track.id) ? .failed : .idle
    }

    /// The tracks as the player takes them: the saved file where there is one, the stream otherwise.
    func songs(for tracks: [RemoteTrack], in library: MusicLibrary) -> [Song] {
        let saved = Dictionary(library.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return tracks.map { track in saved[Self.relativePath(for: track)] ?? track.song }
    }

    /// Returns false when the download failed (the reason is in `lastError`).
    @discardableResult
    func save(_ track: RemoteTrack, into library: MusicLibrary) async -> Bool {
        guard track.canSave, !busy.contains(track.id) else { return true }
        busy.insert(track.id)
        failed.remove(track.id)
        var succeeded = true
        do {
            try await download(track, into: library)
        } catch {
            succeeded = false
            failed.insert(track.id)
            lastError = "“\(track.title)”: \(error.localizedDescription)"
        }
        busy.remove(track.id)
        return succeeded
    }

    /// Saves every track that allows it and isn't in the library yet, one after another.
    func saveAll(_ tracks: [RemoteTrack], into library: MusicLibrary) async {
        let wanted = tracks.filter { $0.canSave }
        queued.formUnion(wanted.map { $0.id })
        for track in wanted {
            queued.remove(track.id)
            let path = Self.relativePath(for: track)
            if library.songs.contains(where: { $0.id == path }) { continue }
            let succeeded = await save(track, into: library)
            if !succeeded {
                // No connection or no space: the rest would fail the same way, one alert each.
                queued.subtract(wanted.map { $0.id })
                break
            }
        }
    }

    // MARK: Internal

    private func download(_ track: RemoteTrack, into library: MusicLibrary) async throws {
        let relativePath = Self.relativePath(for: track)
        let destination = MusicLibrary.documentsURL.appendingPathComponent(relativePath)
        let fm = FileManager.default

        // Leave the phone some room: iOS misbehaves when storage is completely full.
        let space = try? MusicLibrary.documentsURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = space?.volumeAvailableCapacityForImportantUsage,
           free < Int64(track.sizeBytes ?? 0) + 60_000_000 {
            throw DiscoverError.noSpace
        }

        var request = URLRequest(url: track.streamURL)
        request.setValue("Eremu/1.0", forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await URLSession.shared.download(for: request)

        let attributes = try? fm.attributesOfItem(atPath: temp.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            try? fm.removeItem(at: temp)
            throw DiscoverError.badResponse
        }
        // An error page in place of the music is a few hundred bytes of text.
        guard size > 20_000 else {
            try? fm.removeItem(at: temp)
            throw DiscoverError.notAudio
        }

        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: temp, to: destination)

        var entry: [String: Any] = [
            "title": track.title,
            "artist": track.artist,
            "album": track.albumTitle,
            "albumArtist": track.albumArtist ?? track.artist,
            "added": ISO8601DateFormatter().string(from: Date()),
            "size": size,
            "source": track.source,
        ]
        if track.duration > 0 { entry["duration"] = track.duration }
        if track.album != nil, let number = track.trackNumber { entry["track"] = number }
        if let year = track.year { entry["year"] = year }
        if let genre = track.genre { entry["genre"] = genre }
        if let page = track.pageURL { entry["sourceUrl"] = page.absoluteString }
        if let license = track.license { entry["license"] = license }
        if let cover = await saveCover(for: track) { entry["artwork"] = cover }

        await library.register(downloaded: relativePath, entry: entry)
    }

    /// Downloads the track's cover into Artwork/ (one file per album). Returns its path relative to Documents.
    private func saveCover(for track: RemoteTrack) async -> String? {
        guard let url = track.artworkURL else { return nil }
        let owner = Self.safe(track.albumArtist ?? track.artist)
        let stem = "Artwork/\(owner) - \(Self.safe(track.albumTitle))"
        // An album's songs share one cover: reuse the one an earlier song brought.
        for known in ["jpg", "png"] {
            let existing = MusicLibrary.documentsURL.appendingPathComponent(stem + "." + known)
            if FileManager.default.fileExists(atPath: existing.path) { return stem + "." + known }
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }

        let head = [UInt8](data.prefix(4))
        let ext: String
        if head.count >= 2, head[0] == 0xFF, head[1] == 0xD8 {
            ext = "jpg"
        } else if head.count >= 4, head[0] == 0x89, head[1] == 0x50, head[2] == 0x4E, head[3] == 0x47 {
            ext = "png"
        } else {
            return nil // not a picture this app can show
        }

        let relative = stem + "." + ext
        let destination = MusicLibrary.documentsURL.appendingPathComponent(relative)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            return relative
        } catch {
            return nil // the song still plays without its cover
        }
    }

    /// Where a saved track lives, relative to Documents: `Artist/Album/nn Title.mp3`.
    static func relativePath(for track: RemoteTrack) -> String {
        var number = ""
        if track.album != nil, let n = track.trackNumber { number = String(format: "%02d ", n) }
        let folder = safe(track.albumArtist ?? track.artist) + "/" + safe(track.albumTitle)
        return folder + "/" + number + safe(track.title) + ".mp3"
    }

    /// Makes one path component safe as a file name (same rules as the PC importer), and not too long.
    static func safe(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var cleaned = ""
        for scalar in name.unicodeScalars {
            if banned.contains(scalar) { cleaned.append("_") } else { cleaned.unicodeScalars.append(scalar) }
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.count > 80 { cleaned = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces) }
        while cleaned.hasSuffix(".") { cleaned.removeLast() }   // iOS dislikes trailing dots
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }  // a leading dot would hide the file
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Unknown" : cleaned
    }
}
