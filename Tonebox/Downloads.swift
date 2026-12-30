import SwiftUI
import AVFoundation

// Saving Discover songs into the library. A song from YouTube Music is resolved to its audio address
// (YouTubeAudio.swift), downloaded into the app's Documents folder, and listed in library.json
// (MusicLibrary.register) so it shows in Home/Library/Search and syncs with the PC importer — exactly
// like a song pushed from the PC. Nothing here is streamed: the file lives on the iPhone afterwards.

enum DownloadState: Equatable {
    case downloading
    case saved
    case failed(String)
}

enum DownloadError: LocalizedError {
    case noAudio, network, export
    var errorDescription: String? {
        switch self {
        case .noAudio:  return "Couldn’t find this song’s audio to save."
        case .network:  return "The download failed. Check your connection and try again."
        case .export:   return "Couldn’t save this song."
        }
    }
}

/// A song that was downloaded to disk, described in Sendable pieces. The library.json entry is built
/// from this on the main actor (so no loose dictionary crosses between tasks).
private struct SavedSong: Sendable {
    let path: String
    let title: String
    let artist: String
    let album: String?
    let duration: Double
    let year: Int?
    let artworkRel: String?
    let videoId: String
}

@MainActor
final class Downloader: ObservableObject {
    /// State per YouTube video id while and after saving. A song already in the library reports
    /// `.saved` via `state(for:in:)` even without an entry here.
    @Published private(set) var states: [String: DownloadState] = [:]

    func state(for videoId: String, in library: MusicLibrary) -> DownloadState? {
        if let s = states[videoId] { return s }
        return library.isSaved(videoId: videoId) ? .saved : nil
    }

    func isBusy(_ videoId: String) -> Bool {
        if case .downloading? = states[videoId] { return true }
        return false
    }

    /// Saves one Discover song to the library.
    func save(_ item: YTItem, into library: MusicLibrary) {
        guard let videoId = item.videoId else { return }
        if case .downloading? = states[videoId] { return }
        if library.isSaved(videoId: videoId) { states[videoId] = .saved; return }
        states[videoId] = .downloading
        Task {
            do {
                let song = try await Self.fetch(item, videoId: videoId)
                await library.register(downloaded: song.path, entry: Self.entry(from: song))
                states[videoId] = .saved
            } catch {
                states[videoId] = .failed(Self.message(error))
            }
        }
    }

    /// Saves several songs (a whole album or playlist), one after another, then lists them all at once.
    func saveAll(_ items: [YTItem], into library: MusicLibrary) {
        let targets = items.filter { $0.videoId != nil }
        guard !targets.isEmpty else { return }
        Task {
            var saved: [SavedSong] = []
            for item in targets {
                guard let videoId = item.videoId else { continue }
                if case .downloading? = states[videoId] { continue }
                if case .saved? = states[videoId] { continue }
                if library.isSaved(videoId: videoId) { states[videoId] = .saved; continue }
                states[videoId] = .downloading
                do {
                    saved.append(try await Self.fetch(item, videoId: videoId))
                    states[videoId] = .saved
                } catch {
                    states[videoId] = .failed(Self.message(error))
                }
            }
            if !saved.isEmpty {
                await library.registerBatch(saved.map { (path: $0.path, entry: Self.entry(from: $0)) })
            }
        }
    }

    /// The library.json entry for a downloaded song (built on the main actor).
    private static func entry(from s: SavedSong) -> [String: Any] {
        var e: [String: Any] = [
            "title": s.title,
            "artist": s.artist,
            "albumArtist": s.artist,
            "duration": s.duration,
            "added": ISO8601DateFormatter().string(from: Date()),
            "source": "ytmusic:\(s.videoId)",
        ]
        if let album = s.album, !album.isEmpty { e["album"] = album }
        if let year = s.year { e["year"] = year }
        if let artworkRel = s.artworkRel { e["artwork"] = artworkRel }
        return e
    }

    private nonisolated static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Couldn’t save this song."
    }

    // MARK: - Downloading one song (off the main actor)

    private nonisolated static func fetch(_ item: YTItem, videoId: String) async throws -> SavedSong {
        guard let found = try await YouTubeAudio.shared.find(videoId: videoId, title: item.title,
                                                             artist: item.artistNames, durationSeconds: item.seconds) else {
            throw DownloadError.noAudio
        }
        // Only keep real audio — never the last-resort low-res video stream.
        guard found.mimeType.hasPrefix("audio") else { throw DownloadError.noAudio }

        let data = try await download(found.url, userAgent: found.userAgent)
        guard data.count > 50_000 else { throw DownloadError.noAudio }

        let fm = FileManager.default
        let docs = MusicLibrary.documentsURL
        let folder = docs.appendingPathComponent("Discover", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let isMP4 = found.mimeType.hasPrefix("audio/mp4")
        let ext = isMP4 ? "m4a" : (found.mimeType.contains("mpeg") ? "mp3" : "m4a")

        let artist = item.artistNames.isEmpty ? "YouTube Music" : item.artistNames
        let base = sanitize("\(artist) - \(item.title)")
        var fileURL = folder.appendingPathComponent("\(base).\(ext)")
        if fm.fileExists(atPath: fileURL.path) {
            fileURL = folder.appendingPathComponent("\(base) (\(videoId)).\(ext)")
        }
        try? fm.removeItem(at: fileURL)

        // Write the audio. YouTube sometimes serves a song whose media is padded with minutes of
        // trailing silence; when the catalogue told us the real length and the file is much longer,
        // export just the song's own length so no silence is saved.
        let catalogue = item.seconds
        var wrote = false
        if isMP4, catalogue > 0 {
            let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            try data.write(to: tmp, options: .atomic)
            defer { try? fm.removeItem(at: tmp) }
            let asset = AVURLAsset(url: tmp)
            let assetDur = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            if assetDur > catalogue + 8 {
                if (try? await exportTrimmed(asset, to: fileURL, upTo: catalogue)) != nil { wrote = true }
            }
        }
        if !wrote { try data.write(to: fileURL, options: .atomic) }

        // Cover art: the original album cover at high resolution (best effort; the song still saves
        // without it).
        var artworkRel: String?
        if let artURL = await bestArtworkURL(item),
           let artData = try? await download(artURL, userAgent: nil), artData.count > 1000 {
            let artFolder = docs.appendingPathComponent("Artwork", isDirectory: true)
            try? fm.createDirectory(at: artFolder, withIntermediateDirectories: true)
            let artFile = artFolder.appendingPathComponent("\(base) \(videoId).jpg")
            if (try? artData.write(to: artFile, options: .atomic)) != nil {
                artworkRel = relative(artFile, to: docs)
            }
        }

        let duration = catalogue > 0
            ? catalogue
            : ((try? await AVURLAsset(url: fileURL).load(.duration)).map { CMTimeGetSeconds($0) } ?? 0)
        let album = (item.album?.name).flatMap { $0.isEmpty ? nil : $0 }
        return SavedSong(path: relative(fileURL, to: docs), title: item.title, artist: artist,
                         album: album, duration: duration, year: item.year.flatMap { Int($0) },
                         artworkRel: artworkRel, videoId: videoId)
    }

    /// The best cover for a song: the original album cover (fetched from the album page when the song
    /// carries an album id) rather than a possibly cropped row thumbnail, asked for at a high
    /// resolution. Falls back to the song's own thumbnail.
    private nonisolated static func bestArtworkURL(_ item: YTItem) async -> URL? {
        var raw = item.thumb
        if let albumId = item.album?.id, !albumId.isEmpty,
           let album = try? await YTMusic.shared.album(albumId), let cover = album.thumb, !cover.isEmpty {
            raw = cover
        }
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: sizedArt(raw, 1280))
    }

    private nonisolated static func download(_ url: URL, userAgent: String?) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        if let userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DownloadError.network }
        return data
    }

    /// Exports `asset` to an AAC `.m4a` at `out`, keeping only the first `seconds` (drops any trailing
    /// silence YouTube padded the file with, and any video track).
    private nonisolated static func exportTrimmed(_ asset: AVURLAsset, to out: URL, upTo seconds: Double) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw DownloadError.export
        }
        session.outputURL = out
        session.outputFileType = .m4a
        if seconds > 0 {
            session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        if session.status != .completed { throw session.error ?? DownloadError.export }
    }

    // MARK: - Filename / path helpers

    private nonisolated static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var out = s.components(separatedBy: bad).joined(separator: " ")
        out = out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if out.count > 100 { out = String(out.prefix(100)).trimmingCharacters(in: .whitespaces) }
        return out.isEmpty ? "Track" : out
    }

    private nonisolated static func relative(_ url: URL, to base: URL) -> String {
        let b = base.standardizedFileURL.resolvingSymlinksInPath().path
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        if p.hasPrefix(b) {
            return String(p.dropFirst(b.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return url.lastPathComponent
    }
}
