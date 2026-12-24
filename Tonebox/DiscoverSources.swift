import Foundation

// Discover: free music from the web that this app is allowed to play.
//
//  - Audius: artists upload their own music; its public API streams without an account. Saving is offered
//    only for tracks whose artist switched downloads on.
//  - Internet Archive: the Live Music Archive ("etree": concert recordings the bands permit) and netlabels
//    (Creative Commons releases). Other audio collections there are a mix of anything, so they're left out.
//
// Nothing here needs a key. Responses are read as loose JSON because both services are relaxed about
// types (a year can be a number or a string, a creator a string or a list).

/// A song on the web that can be streamed and, where its source allows, saved into the library.
struct RemoteTrack: Identifiable, Hashable {
    let id: String              // "audius:<id>" or "archive:<item>/<file>"
    var title: String
    var artist: String
    var album: String?          // nil: a single
    var trackNumber: Int?
    var year: Int?
    var genre: String?
    var duration: Double        // seconds, 0 when the source doesn't say
    var streamURL: URL
    var artworkURL: URL?
    var canSave: Bool           // the artist / collection allows downloads
    var source: String          // "Audius" or "Internet Archive"
    var pageURL: URL?           // where the song lives on the web
    var license: String?
    var albumArtist: String? = nil  // the release's artist when it differs from the track's (compilations)
    var sizeBytes: Int? = nil       // size of the file, when the source says

    /// Album shown in the library and the player; a single is filed like Apple Music files one.
    var albumTitle: String { album ?? "\(title) - Single" }

    /// The form the player understands. The id is prefixed so it can never collide with a library path.
    var song: Song {
        Song(id: "remote:" + id, url: streamURL, title: title, artist: artist, album: albumTitle,
             albumArtist: albumArtist ?? artist, trackNumber: trackNumber, discNumber: nil, year: year, genre: genre,
             duration: duration, artworkFile: nil, dateAdded: Date(), artworkURL: artworkURL)
    }
}

/// A release or concert on the Internet Archive; its tracks are fetched when it's opened.
struct RemoteAlbum: Identifiable, Hashable {
    let id: String              // archive.org identifier
    var title: String
    var artist: String
    var year: Int?
    var isStreamOnly: Bool      // the band allows listening but not downloading

    var artworkURL: URL? { URL(string: "https://archive.org/services/img/\(id)") }
    var pageURL: URL? { URL(string: "https://archive.org/details/\(id)") }
}

enum DiscoverError: LocalizedError {
    case badResponse
    case notAudio
    case noSpace

    var errorDescription: String? {
        switch self {
        case .noSpace: return "There isn't enough free space on your iPhone."
        case .badResponse: return "The music service didn't answer properly. Try again in a moment."
        case .notAudio: return "The download wasn't a playable song."
        }
    }
}

private enum Web {
    static func json(_ url: URL) async throws -> Any {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Eremu/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw DiscoverError.badResponse
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// A string from a JSON value that may be a string, a number, or a list of either.
    static func text(_ value: Any?) -> String? {
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let list = value as? [Any] { return list.compactMap { text($0) }.first }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    static func strings(_ value: Any?) -> [String] {
        if let list = value as? [Any] { return list.compactMap { text($0) } }
        if let one = text(value) { return [one] }
        return []
    }

    static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    /// "2013-04-19T07:00:00Z", "2010", 2010 -> 2010
    static func year(_ value: Any?) -> Int? {
        guard let s = text(value), let y = Int(s.prefix(4)), y > 1000, y < 3000 else { return nil }
        return y
    }
}

// MARK: - Audius

enum Audius {
    private static let base = "https://api.audius.co/v1"
    private static let appName = "Eremu"

    static func trending() async throws -> [RemoteTrack] {
        try await tracks(path: "/tracks/trending", query: [URLQueryItem(name: "limit", value: "50")])
    }

    static func search(_ query: String) async throws -> [RemoteTrack] {
        try await tracks(path: "/tracks/search", query: [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: "40"),
        ])
    }

    private static func tracks(path: String, query: [URLQueryItem]) async throws -> [RemoteTrack] {
        guard var parts = URLComponents(string: base + path) else { throw DiscoverError.badResponse }
        parts.queryItems = query + [URLQueryItem(name: "app_name", value: appName)]
        guard let url = parts.url else { throw DiscoverError.badResponse }
        let root = try await Web.json(url) as? [String: Any]
        let list = root?["data"] as? [[String: Any]] ?? []
        return list.compactMap { item -> RemoteTrack? in track(from: item) }
    }

    private static func track(from t: [String: Any]) -> RemoteTrack? {
        guard let id = t["id"] as? String, let title = Web.text(t["title"]) else { return nil }
        // Gated tracks need a purchase or a follow in Audius' own app; they can't be played from here.
        let streamable = (t["is_streamable"] as? Bool) ?? true
        let streamGated = (t["is_stream_gated"] as? Bool) ?? false
        guard streamable, !streamGated,
              let stream = URL(string: "\(base)/tracks/\(id)/stream?app_name=\(appName)") else { return nil }

        let user = t["user"] as? [String: Any]
        let artwork = t["artwork"] as? [String: Any]
        let cover = (artwork?["480x480"] as? String) ?? (artwork?["1000x1000"] as? String) ?? (artwork?["150x150"] as? String)
        let downloadable = (t["is_downloadable"] as? Bool) ?? false
        let downloadGated = (t["is_download_gated"] as? Bool) ?? false

        return RemoteTrack(
            id: "audius:" + id,
            title: title,
            artist: Web.text(user?["name"]) ?? Web.text(user?["handle"]) ?? "Unknown Artist",
            album: nil,
            trackNumber: nil,
            year: Web.year(t["release_date"]),
            genre: Web.text(t["genre"]),
            duration: Web.number(t["duration"]) ?? 0,
            streamURL: stream,
            artworkURL: cover.flatMap { URL(string: $0) },
            canSave: downloadable && !downloadGated,
            source: "Audius",
            pageURL: Web.text(t["permalink"]).flatMap { URL(string: "https://audius.co" + $0) },
            license: Web.text(t["license"]))
    }
}

// MARK: - Internet Archive

enum InternetArchive {
    /// Releases and concerts matching `query`; with an empty query, the most downloaded netlabel releases.
    static func search(_ query: String) async throws -> [RemoteAlbum] {
        // Lucene treats these as operators; a song title full of them shouldn't break the search.
        let operators = CharacterSet(charactersIn: "+-&|!(){}[]^\"~*?:\\/")
        let words = query.components(separatedBy: operators).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() // "AND", "OR" and "NOT" in capitals are operators too
        let q = words.isEmpty
            ? "mediatype:audio AND collection:netlabels"
            // Matching only artist, title and subject keeps set lists and reviews from matching everything.
            // Concerts in the Live Music Archive have their own media type, "etree".
            : "(creator:(\(words)) OR title:(\(words)) OR subject:(\(words)))"
                + " AND mediatype:(audio OR etree) AND collection:(etree OR netlabels)"

        guard var parts = URLComponents(string: "https://archive.org/advancedsearch.php") else {
            throw DiscoverError.badResponse
        }
        var items: [URLQueryItem] = [URLQueryItem(name: "q", value: q)]
        for field in ["identifier", "title", "creator", "year", "collection"] {
            items.append(URLQueryItem(name: "fl[]", value: field))
        }
        items.append(URLQueryItem(name: "sort[]", value: "downloads desc"))
        items.append(URLQueryItem(name: "rows", value: "40"))
        items.append(URLQueryItem(name: "output", value: "json"))
        parts.queryItems = items
        guard let url = parts.url else { throw DiscoverError.badResponse }

        let root = try await Web.json(url) as? [String: Any]
        let docs = (root?["response"] as? [String: Any])?["docs"] as? [[String: Any]] ?? []
        return docs.compactMap { doc -> RemoteAlbum? in
            guard let id = doc["identifier"] as? String, !id.isEmpty else { return nil }
            return RemoteAlbum(
                id: id,
                title: Web.text(doc["title"]) ?? id,
                artist: Web.text(doc["creator"]) ?? "Various Artists",
                year: Web.year(doc["year"]),
                isStreamOnly: Web.strings(doc["collection"]).contains("stream_only"))
        }
    }

    /// The MP3 tracks of one release, in track order.
    static func tracks(of album: RemoteAlbum) async throws -> [RemoteTrack] {
        guard let escaped = album.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://archive.org/metadata/\(escaped)") else { throw DiscoverError.badResponse }
        let root = try await Web.json(url) as? [String: Any]
        let info = root?["metadata"] as? [String: Any] ?? [:]
        let files = root?["files"] as? [[String: Any]] ?? []

        let albumArtist = Web.text(info["creator"]) ?? album.artist
        let albumTitle = Web.text(info["title"]) ?? album.title
        let year = Web.year(info["date"]) ?? Web.year(info["year"]) ?? album.year
        let license = Web.text(info["licenseurl"])
        let streamOnly = album.isStreamOnly || Web.strings(info["collection"]).contains("stream_only")

        var mp3s = files.filter { file -> Bool in
            guard let name = file["name"] as? String, name.lowercased().hasSuffix(".mp3") else { return false }
            let isPrivate = (file["private"] as? Bool) == true || Web.text(file["private"]) == "true"
            return !isPrivate
        }
        // Many items carry a low-bitrate copy of every track beside the good one; keep the good ones.
        let good = mp3s.filter { Web.text($0["format"]) != "64Kbps MP3" }
        if !good.isEmpty { mp3s = good }
        // File names carry the running order ("d1t01", "d2t01", "01 - Intro").
        mp3s.sort { a, b in
            let left = a["name"] as? String ?? ""
            let right = b["name"] as? String ?? ""
            return left.localizedStandardCompare(right) == .orderedAscending
        }

        var result: [RemoteTrack] = []
        for file in mp3s {
            guard let name = file["name"] as? String,
                  let path = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let stream = URL(string: "https://archive.org/download/\(escaped)/\(path)") else { continue }
            let stem = ((name as NSString).lastPathComponent as NSString).deletingPathExtension
            result.append(RemoteTrack(
                id: "archive:\(album.id)/\(name)",
                title: Web.text(file["title"]) ?? stem,
                artist: Web.text(file["artist"]) ?? Web.text(file["creator"]) ?? albumArtist,
                album: albumTitle,
                trackNumber: trackNumber(file["track"]),
                year: year,
                genre: Web.text(file["genre"]),
                duration: seconds(file["length"]),
                streamURL: stream,
                artworkURL: album.artworkURL,
                canSave: !streamOnly,
                source: "Internet Archive",
                pageURL: album.pageURL,
                license: license,
                albumArtist: albumArtist,
                sizeBytes: Web.number(file["size"]).map { Int($0) }))
        }

        // Trust the track numbers only when every song has its own; a multi-disc concert that restarts
        // at 1 on each disc is numbered in file order instead.
        let numbers = result.compactMap { $0.trackNumber }
        if numbers.count == result.count, Set(numbers).count == numbers.count {
            result.sort { ($0.trackNumber ?? 0) < ($1.trackNumber ?? 0) }
        } else {
            for i in result.indices { result[i].trackNumber = i + 1 }
        }
        return result
    }

    /// "3", "03/12", 3 -> 3
    private static func trackNumber(_ value: Any?) -> Int? {
        guard let s = Web.text(value), let first = s.split(separator: "/").first,
              let n = Int(first.trimmingCharacters(in: .whitespaces)), n > 0 else { return nil }
        return n
    }

    /// "253.4", "4:13", "1:02:45" -> seconds
    private static func seconds(_ value: Any?) -> Double {
        guard let s = Web.text(value) else { return 0 }
        if let plain = Double(s) { return plain }
        var total = 0.0
        for part in s.split(separator: ":") {
            guard let n = Double(part) else { return 0 }
            total = total * 60 + n
        }
        return total
    }
}
