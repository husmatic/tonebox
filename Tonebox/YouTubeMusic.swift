import Foundation

// Discover is a signed-out YouTube Music client. This file is the catalogue half: YouTube Music's
// own web API (the one music.youtube.com uses), called without an account, for everything you
// browse — search, the home feed, charts, moods & genres, new releases, artists, albums and
// playlists. Read only. Nothing is hosted by Erému; playing a song is a separate lookup that finds
// its audio address itself (see YouTubeAudio.swift).
//
// Ported from VyseTV's Dart client, whose response shapes follow ytmusicapi and Zuno. Responses are
// read as loose JSON (JSONSerialization) because the pages are deep and relaxed about types.

// MARK: - What the pages hold

enum YTKind: Sendable { case song, video, album, artist, playlist, unknown }

struct YTRef: Hashable, Sendable {
    let id: String
    let name: String
}

/// One thing on a page: a song or video (it has a `videoId`), or an album, artist or playlist
/// (opened by `id`). `rowID` gives SwiftUI a unique identity even when the same song shows in two
/// shelves.
struct YTItem: Identifiable, Sendable {
    let rowID = UUID()
    var id: String { rowID.uuidString }

    var kind: YTKind
    var itemID: String            // videoId for a song/video; browseId/playlistId otherwise
    var title: String
    var videoId: String?
    var playlistId: String?
    var artists: [YTRef] = []
    var album: YTRef?
    var thumb: String?            // largest cover URL the page gave
    var duration: String?         // "3:45"
    var plays: String?            // "1.2M plays"
    var subtitle: String = ""
    var year: String?
    var albumType: String?        // Album, Single, EP
    var explicit: Bool = false

    var playable: Bool { videoId != nil }
    var artistNames: String { artists.map { $0.name }.filter { !$0.isEmpty }.joined(separator: ", ") }

    var seconds: Double {
        guard let d = duration else { return 0 }
        return Double(d.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) })
    }

    func copyAs(_ k: YTKind) -> YTItem { var c = self; c.kind = k; return c }
    func withArtists(_ a: [YTRef]) -> YTItem { var c = self; c.artists = a; return c }

    /// An album's song: the album's own cover and artists when the row leaves them out.
    func withAlbum(_ a: YTRef, cover: String, albumArtists: [YTRef]) -> YTItem {
        var c = self
        c.kind = .song
        c.album = a
        if !artists.contains(where: { !$0.id.isEmpty }) { c.artists = albumArtists }
        if thumb == nil { c.thumb = cover }
        return c
    }
}

struct YTShelf: Identifiable, Sendable {
    let id = UUID()
    var title: String
    var items: [YTItem]
    var strapline: String?
    var moreId: String?
    var moreParams: String?
    var grid: Bool = false
}

struct YTSearch: Sendable {
    var top: YTItem?
    var shelves: [YTShelf] = []
    var chips: [YTSearchChip] = []
}

/// A filter YouTube offers for a search (Songs, Albums, Artists, Playlists…). `params` re-runs the
/// same search narrowed to that kind.
struct YTSearchChip: Identifiable, Sendable {
    let id = UUID()
    var title: String
    var params: String
}

struct YTHome: Sendable {
    var shelves: [YTShelf] = []
    var moods: [YTMood] = []
}

struct YTMood: Identifiable, Sendable {
    let id = UUID()
    var title: String
    var browseId: String
    var params: String?
    var color: Int?
}

struct YTArtist: Sendable {
    var id: String
    var name: String
    var thumb: String?
    var subscribers: String?
    var listeners: String?
    var description: String = ""
    var songs: [YTItem] = []
    var allSongsId: String?
    var shelves: [YTShelf] = []
    var radioId: String?
    var shuffleId: String?
}

struct YTAlbum: Sendable {
    var id: String
    var playlistId: String?
    var title: String
    var type: String = "Album"
    var year: String?
    var artists: [YTRef] = []
    var thumb: String?
    var info: String = ""
    var description: String = ""
    var tracks: [YTItem] = []
    var more: [YTShelf] = []
}

struct YTPlaylist: Sendable {
    var id: String
    var title: String
    var author: String = ""
    var thumb: String?
    var info: String = ""
    var description: String = ""
    var tracks: [YTItem] = []
    var count: Int?
}

enum YTMusicError: LocalizedError {
    case http(Int)
    case badResponse
    case playlistUnavailable

    var errorDescription: String? {
        switch self {
        case .http(let code): return "YouTube Music answered \(code)."
        case .badResponse: return "YouTube Music didn't answer properly. Try again in a moment."
        case .playlistUnavailable: return "This playlist is private or doesn't exist."
        }
    }
}

// MARK: - The client

/// Browses YouTube Music signed out. An actor so the visitor id and the short answer cache are
/// safe to touch from any screen.
actor YTMusic {
    static let shared = YTMusic()

    private static let base = "https://music.youtube.com/youtubei/v1"
    private static let ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/137.0.0.0 Safari/537.36"

    /// The web client's version is a build date; a recent one is accepted.
    private static var version: String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = cal.dateComponents([.year, .month, .day], from: Date().addingTimeInterval(-2 * 86400))
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "1.\(c.year ?? 2024)\(pad(c.month ?? 1))\(pad(c.day ?? 1)).01.00"
    }

    private var visitor: String?
    private var store: [String: (Date, Any)] = [:]

    private func cached<T>(_ key: String, keep: TimeInterval = 600, _ load: () async throws -> T) async throws -> T {
        if let hit = store[key], Date().timeIntervalSince(hit.0) < keep, let value = hit.1 as? T {
            return value
        }
        let value = try await load()
        store[key] = (Date(), value as Any)
        if store.count > 120, let first = store.keys.first { store.removeValue(forKey: first) }
        return value
    }

    private func post(_ endpoint: String, _ body: [String: Any], query: String = "") async throws -> [String: Any] {
        guard let url = URL(string: "\(Self.base)/\(endpoint)?prettyPrint=false\(query)") else {
            throw YTMusicError.badResponse
        }
        var client: [String: Any] = ["clientName": "WEB_REMIX", "clientVersion": Self.version, "hl": "en", "gl": "US"]
        if let visitor { client["visitorData"] = visitor }
        var payload = body
        payload["context"] = ["client": client, "user": [String: Any]()]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        request.setValue("67", forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(Self.version, forHTTPHeaderField: "X-Youtube-Client-Version")
        if let visitor { request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw YTMusicError.http(status) }
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YTMusicError.badResponse
        }
        if visitor == nil { visitor = ytString(ytDig(j, ["responseContext", "visitorData"])) }
        return j
    }

    private func browse(_ browseId: String, params: String? = nil) async throws -> [String: Any] {
        var body: [String: Any] = ["browseId": browseId]
        if let params { body["params"] = params }
        return try await post("browse", body)
    }

    // MARK: Search

    /// Everything for `query`: a top result and shelves (songs, albums, artists…), plus the filter
    /// chips YouTube offers. `params` narrows the search to one filter (a chip's value).
    ///
    /// Signed out, YouTube wraps most results in `itemSectionRenderer` — one result row each, with no
    /// shelf around them — so the old parser (which only read top-level shelves) saw just the first
    /// artist. This unwraps those sections and groups the loose rows by kind.
    func search(_ query: String, params: String? = nil) async throws -> YTSearch {
        try await cached("s/\(query)/\(params ?? "")") {
            var body: [String: Any] = ["query": query]
            if let params { body["params"] = params }
            let j = try await self.post("search", body)
            let root = ytDig(j, ["contents", "tabbedSearchResultsRenderer", "tabs", 0, "tabRenderer", "content", "sectionListRenderer"])

            var top: YTItem?
            var shelves: [YTShelf] = []
            var loose: [YTItem] = []

            // One section's renderer: a top-result card, a titled shelf, or a single bare result row.
            func absorb(_ node: Any?) {
                guard let node = node as? [String: Any] else { return }
                if let card = node["musicCardShelfRenderer"] as? [String: Any] {
                    if top == nil { top = ytCardShelf(card) }
                    var more: [YTItem] = []
                    for c in ytList(card["contents"]) {
                        guard let item = ytResponsive(ytDig(c, ["musicResponsiveListItemRenderer"])) else { continue }
                        if let t = top, t.kind == .artist, item.artists.isEmpty {
                            more.append(item.withArtists([YTRef(id: t.itemID, name: t.title)]))
                        } else {
                            more.append(item)
                        }
                    }
                    if !more.isEmpty { shelves.append(YTShelf(title: "Top result", items: more)) }
                } else if let shelf = node["musicShelfRenderer"] as? [String: Any] {
                    let title = ytText(shelf["title"]) ?? ""
                    let items = ytList(shelf["contents"]).compactMap { ytResponsive(ytDig($0, ["musicResponsiveListItemRenderer"])) }
                    if !items.isEmpty { shelves.append(YTShelf(title: title, items: items)) }
                } else if let row = ytResponsive(node["musicResponsiveListItemRenderer"]) {
                    loose.append(row)
                }
            }

            for case let s as [String: Any] in ytList(ytDig(root, ["contents"])) {
                if let inner = s["itemSectionRenderer"] as? [String: Any] {
                    for c in ytList(inner["contents"]) { absorb(c) }
                } else {
                    absorb(s)
                }
            }
            shelves.append(contentsOf: ytGroupRows(loose))

            let chips = ytSearchChips(ytDig(root, ["header", "chipCloudRenderer", "chips"]))
            return YTSearch(top: top, shelves: shelves, chips: chips)
        }
    }

    // MARK: Browse pages

    /// The home feed: Quick picks, mixes, new releases… (a few pages of it) plus the mood chips.
    func home() async throws -> YTHome {
        try await cached("home", keep: 1800) {
            let j = try await self.browse("FEmusic_home")
            let listRoot = ytDig(j, ["contents", "singleColumnBrowseResultsRenderer", "tabs", 0, "tabRenderer", "content", "sectionListRenderer"])
            var shelves = ytShelves(ytDig(listRoot, ["contents"]))
            var moods: [YTMood] = []
            for c in ytList(ytDig(listRoot, ["header", "chipCloudRenderer", "chips"])) {
                let chip = ytDig(c, ["chipCloudChipRenderer"])
                guard let title = ytText(ytDig(chip, ["text"])),
                      let ep = ytDig(chip, ["navigationEndpoint", "browseEndpoint"]) as? [String: Any],
                      ep["params"] != nil else { continue }
                moods.append(YTMood(title: title, browseId: ytString(ep["browseId"]) ?? "FEmusic_home", params: ytString(ep["params"])))
            }
            var token = ytString(ytDig(listRoot, ["continuations", 0, "nextContinuationData", "continuation"]))
            var page = 0
            while page < 3, let t = token {
                page += 1
                do {
                    let more = try await self.post("browse", [:], query: "&ctoken=\(t)&continuation=\(t)&type=next")
                    let c = ytDig(more, ["continuationContents", "sectionListContinuation"])
                    shelves.append(contentsOf: ytShelves(ytDig(c, ["contents"])))
                    token = ytString(ytDig(c, ["continuations", 0, "nextContinuationData", "continuation"]))
                } catch {
                    break
                }
            }
            return YTHome(shelves: shelves, moods: moods)
        }
    }

    /// A page made of shelves: a mood or genre, charts, new releases, a home chip.
    func shelvesPage(_ browseId: String, params: String? = nil) async throws -> [YTShelf] {
        try await cached("p/\(browseId)/\(params ?? "")") {
            let j = try await self.browse(browseId, params: params)
            let tabs = ytDig(j, ["contents", "singleColumnBrowseResultsRenderer", "tabs", 0, "tabRenderer", "content", "sectionListRenderer", "contents"])
            var out = ytShelves(tabs)
            for case let s as [String: Any] in ytList(tabs) {
                guard let grid = s["gridRenderer"] as? [String: Any] else { continue }
                var items: [YTItem] = []
                for c in ytList(grid["items"]) {
                    if let item = ytTwoRow(ytDig(c, ["musicTwoRowItemRenderer"])) { items.append(item) }
                }
                if !items.isEmpty {
                    out.append(YTShelf(title: ytText(ytDig(grid, ["header", "gridHeaderRenderer", "title"])) ?? "", items: items, grid: true))
                }
            }
            return out
        }
    }

    /// Moods & genres: the buttons, grouped ("Moods & moments", "Genres").
    func moods() async throws -> [(String, [YTMood])] {
        try await cached("moods", keep: 21600) {
            let j = try await self.browse("FEmusic_moods_and_genres")
            let sections = ytDig(j, ["contents", "singleColumnBrowseResultsRenderer", "tabs", 0, "tabRenderer", "content", "sectionListRenderer", "contents"])
            var out: [(String, [YTMood])] = []
            for case let s as [String: Any] in ytList(sections) {
                guard let grid = s["gridRenderer"] as? [String: Any] else { continue }
                let title = ytText(ytDig(grid, ["header", "gridHeaderRenderer", "title"])) ?? ""
                var items: [YTMood] = []
                for c in ytList(grid["items"]) {
                    let b = ytDig(c, ["musicNavigationButtonRenderer"])
                    guard let name = ytText(ytDig(b, ["buttonText"])),
                          let ep = ytDig(b, ["clickCommand", "browseEndpoint"]) as? [String: Any] else { continue }
                    let color = ytInt(ytDig(b, ["solid", "leftStripeColor"]))
                    items.append(YTMood(title: name, browseId: ytString(ep["browseId"]) ?? "", params: ytString(ep["params"]), color: color))
                }
                if !items.isEmpty { out.append((title, items)) }
            }
            return out
        }
    }

    func charts() async throws -> [YTShelf] { try await shelvesPage("FEmusic_charts") }
    func newReleases() async throws -> [YTShelf] { try await shelvesPage("FEmusic_new_releases") }

    /// An artist: header, top songs, albums, singles, videos and who fans also like.
    func artist(_ id: String) async throws -> YTArtist {
        try await cached("a/\(id)") {
            let j = try await self.browse(id)
            let header = ytFirstOf(j["header"], ["musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer", "musicHeaderRenderer"])
            let name = ytText(ytDig(header, ["title"])) ?? ""
            let thumb = ytThumb(ytDig(header, ["thumbnail"])) ?? ytThumb(ytDig(header, ["foregroundThumbnail"]))
            let subs = ytText(ytDig(header, ["subscriptionButton", "subscribeButtonRenderer", "subscriberCountText"]))
                ?? ytText(ytDig(header, ["subscriptionButton", "subscribeButtonRenderer", "shortSubscriberCountText"]))
            let monthly = ytText(ytDig(header, ["monthlyListenerCount"]))
            var description = ytText(ytDig(header, ["description"])) ?? ""
            let radio = ytString(ytDig(header, ["startRadioButton", "buttonRenderer", "navigationEndpoint", "watchPlaylistEndpoint", "playlistId"]))
            let shuffle = ytString(ytDig(header, ["playButton", "buttonRenderer", "navigationEndpoint", "watchPlaylistEndpoint", "playlistId"]))
            let sections = ytDig(j, ["contents", "singleColumnBrowseResultsRenderer", "tabs", 0, "tabRenderer", "content", "sectionListRenderer", "contents"])
            var songs: [YTItem] = []
            var allSongs: String?
            var shelves: [YTShelf] = []
            for case let s as [String: Any] in ytList(sections) {
                if let shelf = s["musicShelfRenderer"] as? [String: Any] {
                    songs = ytList(shelf["contents"]).compactMap { ytResponsive(ytDig($0, ["musicResponsiveListItemRenderer"])) }
                    allSongs = ytString(ytDig(shelf, ["title", "runs", 0, "navigationEndpoint", "browseEndpoint", "browseId"]))
                        ?? ytString(ytDig(shelf, ["bottomEndpoint", "browseEndpoint", "browseId"]))
                    continue
                }
                if description.isEmpty, let about = s["musicDescriptionShelfRenderer"] as? [String: Any] {
                    description = ytText(about["description"]) ?? ""
                }
                if let c = s["musicCarouselShelfRenderer"] as? [String: Any], let sh = ytCarousel(c) {
                    shelves.append(sh)
                }
            }
            return YTArtist(id: id, name: name, thumb: thumb, subscribers: subs, listeners: monthly,
                            description: description, songs: songs, allSongsId: allSongs, shelves: shelves,
                            radioId: radio, shuffleId: shuffle)
        }
    }

    /// An album (or single, or EP) and its songs.
    func album(_ browseId: String) async throws -> YTAlbum {
        try await cached("al/\(browseId)") {
            let j = try await self.browse(browseId)
            let tab = ytDig(j, ["contents", "twoColumnBrowseResultsRenderer", "tabs", 0, "tabRenderer", "content", "sectionListRenderer", "contents", 0])
            let h = ytFirstOf(tab, ["musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer"])
                ?? ytFirstOf(j["header"], ["musicDetailHeaderRenderer"])
            let title = ytText(ytDig(h, ["title"])) ?? ""
            let sub = ytRuns(ytDig(h, ["subtitle"]))
            let type = sub.first?.text ?? "Album"
            let year = sub.map { $0.text }.first(where: ytIsYear)
            var artists = ytRuns(ytDig(h, ["straplineTextOne"])).compactMap { run in run.artistId.map { YTRef(id: $0, name: run.text) } }
            if artists.isEmpty { artists = sub.compactMap { run in run.artistId.map { YTRef(id: $0, name: run.text) } } }
            let thumb = ytThumb(ytDig(h, ["thumbnail"]))
            let second = ytText(ytDig(h, ["secondSubtitle"])) ?? ""
            let description = ytText(ytDig(h, ["description", "musicDescriptionShelfRenderer", "description"])) ?? ""
            let shelf = ytDig(j, ["contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer", "contents", 0, "musicShelfRenderer"])
            let playlistId = ytString(ytDig(shelf, ["contents", 0, "musicResponsiveListItemRenderer", "overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint", "watchEndpoint", "playlistId"]))
                ?? ytFirstGroup(#"list=([\w-]+)"#, in: ytString(ytDig(j, ["microformat", "microformatDataRenderer", "urlCanonical"])) ?? "")
            var tracks: [YTItem] = []
            for c in ytList(ytDig(shelf, ["contents"])) {
                guard let item = ytResponsive(ytDig(c, ["musicResponsiveListItemRenderer"])), item.videoId != nil else { continue }
                tracks.append(item.withAlbum(YTRef(id: browseId, name: title), cover: thumb ?? "", albumArtists: artists))
            }
            var more: [YTShelf] = []
            for case let s as [String: Any] in ytList(ytDig(j, ["contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer", "contents"])) {
                if let c = s["musicCarouselShelfRenderer"] as? [String: Any], let sh = ytCarousel(c) { more.append(sh) }
            }
            return YTAlbum(id: browseId, playlistId: playlistId, title: title, type: type, year: year,
                           artists: artists, thumb: thumb, info: second, description: description, tracks: tracks, more: more)
        }
    }

    /// A playlist and its songs, page by page up to `limit`.
    func playlist(_ id: String, limit: Int = 200) async throws -> YTPlaylist {
        try await cached("pl/\(id)") {
            let browseId = id.hasPrefix("VL") ? id : "VL\(id)"
            let j = try await self.browse(browseId)
            let tab = ytDig(j, ["contents", "twoColumnBrowseResultsRenderer", "tabs", 0, "tabRenderer", "content", "sectionListRenderer", "contents", 0])
            let h0 = ytFirstOf(tab, ["musicResponsiveHeaderRenderer", "musicEditablePlaylistDetailHeaderRenderer"])
                ?? ytFirstOf(j["header"], ["musicDetailHeaderRenderer"])
            let head = (h0?["header"] as? [String: Any]).flatMap { ytFirstOf($0, ["musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer"]) } ?? h0
            let title = ytText(ytDig(head, ["title"])) ?? ""
            let strap = ytRuns(ytDig(head, ["straplineTextOne"])).map { $0.text }.joined()
            let author = !strap.isEmpty ? strap : (ytString(ytDig(head, ["facepile", "avatarStackViewModel", "text", "content"])) ?? "")
            let sub = ytText(ytDig(head, ["subtitle"])) ?? ""
            let info = ytText(ytDig(head, ["secondSubtitle"])) ?? ""
            let description = ytText(ytDig(head, ["description", "musicDescriptionShelfRenderer", "description"])) ?? ""
            let thumb = ytThumb(ytDig(head, ["thumbnail"]))
            let shelf = ytFirstOf(ytDig(j, ["contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer", "contents", 0]), ["musicPlaylistShelfRenderer", "musicShelfRenderer"])
            let counted = ytSongCount(info) ?? ytSongCount(sub)

            var tracks: [YTItem] = []
            var token: String?
            func take(_ contents: Any?) {
                token = nil
                for c in ytList(contents) {
                    if let item = ytResponsive(ytDig(c, ["musicResponsiveListItemRenderer"])), item.videoId != nil {
                        tracks.append(item)
                    }
                    if let t = ytString(ytDig(c, ["continuationItemRenderer", "continuationEndpoint", "continuationCommand", "token"])) {
                        token = t
                    }
                }
            }
            take(ytDig(shelf, ["contents"]))
            if token == nil { token = ytString(ytDig(shelf, ["continuations", 0, "nextContinuationData", "continuation"])) }

            var asked = Set<String>()
            while let t = token, tracks.count < limit {
                if !asked.insert(t).inserted { break }
                let more: [String: Any]
                do { more = try await self.post("browse", ["continuation": t]) } catch { break }
                let items = ytDig(more, ["onResponseReceivedActions", 0, "appendContinuationItemsAction", "continuationItems"])
                    ?? ytDig(more, ["continuationContents", "musicPlaylistShelfContinuation", "contents"])
                let before = tracks.count
                take(items)
                if token == nil {
                    token = ytString(ytDig(more, ["continuationContents", "musicPlaylistShelfContinuation", "continuations", 0, "nextContinuationData", "continuation"]))
                }
                if tracks.count == before { break }
            }
            if tracks.isEmpty && title.isEmpty { throw YTMusicError.playlistUnavailable }
            return YTPlaylist(id: String(browseId.dropFirst(2)), title: title, author: author, thumb: thumb,
                              info: info.isEmpty ? sub : info, description: description,
                              tracks: Array(tracks.prefix(limit)), count: counted)
        }
    }

    /// What plays after `videoId`: a radio of songs like it (YouTube Music's own "up next").
    func radio(_ videoId: String, playlistId: String? = nil) async throws -> [YTItem] {
        try await cached("r/\(videoId)") {
            let j = try await self.post("next", [
                "videoId": videoId,
                "playlistId": playlistId ?? "RDAMVM\(videoId)",
                "isAudioOnly": true,
                "tunerSettingValue": "AUTOMIX_SETTING_NORMAL",
                "enablePersistentPlaylistPanel": true,
            ])
            return ytPanel(j)
        }
    }

    /// Plays a whole playlist the way an artist's "Shuffle" or "Radio" does.
    func watchPlaylist(_ playlistId: String) async throws -> [YTItem] {
        try await cached("w/\(playlistId)") {
            let j = try await self.post("next", ["playlistId": playlistId, "isAudioOnly": true, "enablePersistentPlaylistPanel": true])
            return ytPanel(j)
        }
    }
}

// MARK: - Turning catalogue items into songs the player understands

extension YTItem {
    /// The player's own model. Nil for a row that isn't a playable song/video.
    var asSong: Song? {
        guard let videoId else { return nil }
        let name = artistNames.isEmpty ? subtitle : artistNames
        return Song(
            id: "remote:ytmusic:\(videoId)",
            url: YTPlayback.url(videoId: videoId),
            title: title,
            artist: name.isEmpty ? "YouTube Music" : name,
            album: album?.name ?? "",
            albumArtist: name,
            trackNumber: nil, discNumber: nil,
            year: year.flatMap { Int($0) },
            genre: nil,
            duration: seconds,
            artworkFile: nil,
            dateAdded: Date(),
            artworkURL: thumb.flatMap { URL(string: sizedArt($0, 544)) })
    }
}

/// The playable songs of a list of items, in order.
func ytSongs(_ items: [YTItem]) -> [Song] { items.compactMap { $0.asSong } }

/// How a YouTube song is carried through the player: a `ytmusic:///<videoId>` URL (a non-file URL,
/// so `Song.isRemote` is true). The audio address is found only when the song is about to play.
enum YTPlayback {
    static let scheme = "ytmusic"
    static func url(videoId: String) -> URL { URL(string: "\(scheme):///\(videoId)") ?? URL(string: "\(scheme):///")! }
    static func videoId(from url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        let id = url.lastPathComponent
        return id.isEmpty || id == "/" ? nil : id
    }
}

// MARK: - Parsing (pure; follows ytmusicapi's response shapes)

/// Groups bare search rows (each delivered in its own `itemSectionRenderer`, with no shelf) by kind
/// into titled shelves: Songs, Videos, Albums, Artists, Playlists. Rows of an unknown kind (podcasts
/// and the like, which open nothing useful here) are left out.
private func ytGroupRows(_ rows: [YTItem]) -> [YTShelf] {
    guard !rows.isEmpty else { return [] }
    let groups: [(String, YTKind)] = [
        ("Songs", .song), ("Videos", .video), ("Albums", .album),
        ("Artists", .artist), ("Playlists", .playlist),
    ]
    var out: [YTShelf] = []
    for (title, kind) in groups {
        let items = rows.filter { $0.kind == kind }
        if !items.isEmpty { out.append(YTShelf(title: title, items: items)) }
    }
    return out
}

/// The filter chips in a search response (Songs, Albums, Artists…), each with the opaque params that
/// re-run the search narrowed to it. Chips without a search params (e.g. the selected one) are left out.
private func ytSearchChips(_ chips: Any?) -> [YTSearchChip] {
    var out: [YTSearchChip] = []
    var seen = Set<String>()
    for c in ytList(chips) {
        let r = ytDig(c, ["chipCloudChipRenderer"])
        guard let title = ytText(ytDig(r, ["text"])), !title.isEmpty,
              let params = ytString(ytDig(r, ["navigationEndpoint", "searchEndpoint", "params"])),
              seen.insert(title).inserted else { continue }
        out.append(YTSearchChip(title: title, params: params))
    }
    return out
}

private func ytShelves(_ contents: Any?) -> [YTShelf] {
    var out: [YTShelf] = []
    for case let s as [String: Any] in ytList(contents) {
        if let c = s["musicCarouselShelfRenderer"] as? [String: Any] {
            if let sh = ytCarousel(c) { out.append(sh) }
            continue
        }
        if let shelf = s["musicShelfRenderer"] as? [String: Any] {
            let items = ytList(shelf["contents"]).compactMap { ytResponsive(ytDig($0, ["musicResponsiveListItemRenderer"])) }
            if !items.isEmpty { out.append(YTShelf(title: ytText(shelf["title"]) ?? "", items: items)) }
        }
    }
    return out
}

private func ytCarousel(_ c: [String: Any]) -> YTShelf? {
    let head = ytDig(c, ["header", "musicCarouselShelfBasicHeaderRenderer"])
    let title = ytText(ytDig(head, ["title"])) ?? ""
    let strap = ytText(ytDig(head, ["strapline"]))
    let more = ytDig(head, ["moreContentButton", "buttonRenderer", "navigationEndpoint", "browseEndpoint"])
        ?? ytDig(head, ["title", "runs", 0, "navigationEndpoint", "browseEndpoint"])
    var items: [YTItem] = []
    for x in ytList(c["contents"]) {
        if let item = ytTwoRow(ytDig(x, ["musicTwoRowItemRenderer"])) ?? ytResponsive(ytDig(x, ["musicResponsiveListItemRenderer"])) {
            items.append(item)
        }
    }
    guard !items.isEmpty else { return nil }
    let moreMap = more as? [String: Any]
    return YTShelf(title: title, items: items, strapline: strap,
                   moreId: ytString(moreMap?["browseId"]), moreParams: ytString(moreMap?["params"]))
}

private func ytCardShelf(_ card: [String: Any]) -> YTItem? {
    guard let title = ytText(card["title"]) else { return nil }
    let ep = ytDig(card, ["title", "runs", 0, "navigationEndpoint"])
    let sub = ytRuns(card["subtitle"])
    let thumb = ytThumb(ytDig(card, ["thumbnail"]))
    return ytFromEndpoint(ep, title: title, sub: sub, thumb: thumb)
}

/// A card in a carousel: an album, playlist, artist, song or video.
private func ytTwoRow(_ r: Any?) -> YTItem? {
    guard let r = r as? [String: Any], let title = ytText(r["title"]) else { return nil }
    let sub = ytRuns(r["subtitle"])
    let thumb = ytThumb(ytDig(r, ["thumbnailRenderer"]))
    let explicit = ytList(r["subtitleBadges"]).contains { ytString(ytDig($0, ["musicInlineBadgeRenderer", "icon", "iconType"])) == "MUSIC_EXPLICIT_BADGE" }
    return ytFromEndpoint(r["navigationEndpoint"], title: title, sub: sub, thumb: thumb, explicit: explicit)
}

private func ytFromEndpoint(_ ep: Any?, title: String, sub: [YTRun], thumb: String?, explicit: Bool = false) -> YTItem? {
    guard let ep = ep as? [String: Any] else { return nil }
    let artists = sub.compactMap { run in run.artistId.map { YTRef(id: $0, name: run.text) } }
    let album = sub.compactMap { run in run.albumId.map { YTRef(id: $0, name: run.text) } }.first
    let words = sub.map { $0.text }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0 != " • " }

    if let watch = ep["watchEndpoint"] as? [String: Any], let videoId = ytString(watch["videoId"]) {
        let type = ytString(ytDig(watch, ["watchEndpointMusicSupportedConfigs", "watchEndpointMusicConfig", "musicVideoType"]))
        let isSong = type == "MUSIC_VIDEO_TYPE_ATV" || words.first == "Song"
        let fallbackArtist = words.first { $0 != "Song" && $0 != "Video" } ?? ""
        return YTItem(kind: isSong ? .song : .video, itemID: videoId, title: title, videoId: videoId,
                      playlistId: ytString(watch["playlistId"]),
                      artists: artists.isEmpty ? (fallbackArtist.isEmpty ? [] : [YTRef(id: "", name: fallbackArtist)]) : artists,
                      album: album, thumb: thumb, subtitle: words.joined(separator: " · "), explicit: explicit)
    }
    if let watchList = ep["watchPlaylistEndpoint"] as? [String: Any], let playlistId = ytString(watchList["playlistId"]) {
        return YTItem(kind: .playlist, itemID: playlistId, title: title, playlistId: playlistId,
                      artists: artists, thumb: thumb, subtitle: words.joined(separator: " · "))
    }
    guard let browse = ep["browseEndpoint"] as? [String: Any], let id = ytString(browse["browseId"]) else { return nil }
    let page = ytString(ytDig(browse, ["browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig", "pageType"]))
    let kind: YTKind
    switch page {
    case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL", "MUSIC_PAGE_TYPE_LIBRARY_ARTIST":
        kind = .artist
    case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK":
        kind = .album
    case "MUSIC_PAGE_TYPE_PLAYLIST":
        kind = .playlist
    default:
        kind = id.hasPrefix("UC") ? .artist : (id.hasPrefix("MPRE") ? .album : (id.hasPrefix("VL") ? .playlist : .unknown))
    }
    let year = words.first(where: ytIsYear)
    let itemID = (kind == .playlist && id.hasPrefix("VL")) ? String(id.dropFirst(2)) : id
    return YTItem(kind: kind, itemID: itemID, title: title,
                  playlistId: kind == .playlist ? itemID : nil,
                  artists: artists, album: album, thumb: thumb,
                  subtitle: words.joined(separator: " · "), year: year,
                  albumType: kind == .album ? (words.first { $0 == "Album" || $0 == "Single" || $0 == "EP" } ?? "Album") : nil,
                  explicit: explicit)
}

/// A row in a list: a song (search, album, playlist, top songs) or an album, artist, playlist.
private func ytResponsive(_ r: Any?) -> YTItem? {
    guard let r = r as? [String: Any] else { return nil }
    let cols = ytList(r["flexColumns"]).map { ytRuns(ytDig($0, ["musicResponsiveListItemFlexColumnRenderer", "text"])) }
    guard let firstCol = cols.first, !firstCol.isEmpty else { return nil }
    let title = firstCol.map { $0.text }.joined()
    let rest = Array(cols.dropFirst().joined())
    let thumb = ytThumb(ytDig(r, ["thumbnail"]))
    let explicit = ytList(r["badges"]).contains { ytString(ytDig($0, ["musicInlineBadgeRenderer", "icon", "iconType"])) == "MUSIC_EXPLICIT_BADGE" }
    let fixed = ytText(ytDig(r, ["fixedColumns", 0, "musicResponsiveListItemFixedColumnRenderer", "text"]))

    let videoId = ytString(ytDig(r, ["playlistItemData", "videoId"]))
        ?? ytString(ytDig(r, ["overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint", "watchEndpoint", "videoId"]))
        ?? ytString(ytDig(r, ["flexColumns", 0, "musicResponsiveListItemFlexColumnRenderer", "text", "runs", 0, "navigationEndpoint", "watchEndpoint", "videoId"]))

    if let rowBrowse = ytDig(r, ["navigationEndpoint", "browseEndpoint"]), videoId == nil {
        return ytFromEndpoint(["browseEndpoint": rowBrowse], title: title, sub: rest, thumb: thumb, explicit: explicit)
    }
    guard let videoId else { return nil }

    let words = rest.map { $0.text }.filter { let t = $0.trimmingCharacters(in: .whitespaces); return !t.isEmpty && $0 != " • " && $0 != " & " && $0 != ", " }
    let duration = ([fixed].compactMap { $0 } + words).first { ytIsDuration($0) }
    let artists = rest.compactMap { run in run.artistId.map { YTRef(id: $0, name: run.text) } }
    let album = rest.compactMap { run in run.albumId.map { YTRef(id: $0, name: run.text) } }.first
    let type = ytString(ytDig(r, ["overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint", "watchEndpoint", "watchEndpointMusicSupportedConfigs", "watchEndpointMusicConfig", "musicVideoType"]))
    let kind: YTKind = (words.first == "Video" || type == "MUSIC_VIDEO_TYPE_UGC" || type == "MUSIC_VIDEO_TYPE_OMV") ? .video : .song
    let plain: [YTRef]
    if !artists.isEmpty {
        plain = artists
    } else {
        plain = words.filter { $0 != "Song" && $0 != "Video" && $0 != duration && !ytEndsWith($0, "plays", "views") && $0 != album?.name }
            .prefix(1).map { YTRef(id: "", name: $0) }
    }
    return YTItem(kind: kind, itemID: videoId, title: title, videoId: videoId,
                  artists: plain, album: album, thumb: thumb, duration: duration,
                  plays: words.first { ytEndsWith($0, "plays", "views") },
                  subtitle: words.joined(separator: " · "), explicit: explicit)
}

/// The songs in a watch/radio panel (the "up next" queue).
private func ytPanel(_ j: [String: Any]) -> [YTItem] {
    let panel = ytDig(j, ["contents", "singleColumnMusicWatchNextResultsRenderer", "tabbedRenderer", "watchNextTabbedResultsRenderer", "tabs", 0, "tabRenderer", "content", "musicQueueRenderer", "content", "playlistPanelRenderer", "contents"])
    var out: [YTItem] = []
    for c in ytList(panel) {
        let v = ytDig(c, ["playlistPanelVideoRenderer"]) ?? ytDig(c, ["playlistPanelVideoWrapperRenderer", "primaryRenderer", "playlistPanelVideoRenderer"])
        if let item = ytPanelVideo(v) { out.append(item) }
    }
    return out
}

private func ytPanelVideo(_ v: Any?) -> YTItem? {
    guard let v = v as? [String: Any], let videoId = ytString(v["videoId"]) else { return nil }
    let by = ytRuns(v["longBylineText"])
    let artists = by.compactMap { run in run.artistId.map { YTRef(id: $0, name: run.text) } }
    let album = by.compactMap { run in run.albumId.map { YTRef(id: $0, name: run.text) } }.first
    let words = by.map { $0.text }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0 != " • " }
    let type = ytString(ytDig(v, ["navigationEndpoint", "watchEndpoint", "watchEndpointMusicSupportedConfigs", "watchEndpointMusicConfig", "musicVideoType"]))
    return YTItem(kind: type == "MUSIC_VIDEO_TYPE_ATV" ? .song : .video, itemID: videoId, title: ytText(v["title"]) ?? "",
                  videoId: videoId,
                  artists: artists.isEmpty ? (words.first.map { [YTRef(id: "", name: $0)] } ?? []) : artists,
                  album: album, thumb: ytThumbList(ytDig(v, ["thumbnail", "thumbnails"])),
                  duration: ytText(v["lengthText"]),
                  explicit: ytList(v["badges"]).contains { ytString(ytDig($0, ["musicInlineBadgeRenderer", "icon", "iconType"])) == "MUSIC_EXPLICIT_BADGE" })
}

// MARK: - JSON helpers

struct YTRun { let text: String; let artistId: String?; let albumId: String? }

/// Walks a path of string keys and integer indices through loose JSON.
func ytDig(_ value: Any?, _ path: [Any]) -> Any? {
    var v = value
    for key in path {
        if let k = key as? String, let m = v as? [String: Any] {
            v = m[k]
        } else if let i = key as? Int, let a = v as? [Any], i >= 0, i < a.count {
            v = a[i]
        } else {
            return nil
        }
    }
    return v
}

func ytList(_ v: Any?) -> [Any] { v as? [Any] ?? [] }
func ytString(_ v: Any?) -> String? { v as? String }

func ytInt(_ v: Any?) -> Int? {
    if let n = v as? NSNumber { return n.intValue }
    if let s = v as? String { return Int(s) }
    return nil
}

func ytFirstOf(_ v: Any?, _ keys: [String]) -> [String: Any]? {
    guard let m = v as? [String: Any] else { return nil }
    for k in keys { if let x = m[k] as? [String: Any] { return x } }
    return nil
}

/// A string from a simpleText or runs value.
func ytText(_ v: Any?) -> String? {
    guard let m = v as? [String: Any] else { return nil }
    if let s = m["simpleText"] as? String { return s }
    if let runs = m["runs"] as? [Any] {
        return runs.map { ($0 as? [String: Any])?["text"] as? String ?? "" }.joined()
    }
    return nil
}

/// The runs of a value, each with the artist/album it links to (when it links to one).
func ytRuns(_ v: Any?) -> [YTRun] {
    var out: [YTRun] = []
    for case let r as [String: Any] in ytList(ytDig(v, ["runs"])) {
        let text = r["text"] as? String ?? ""
        var artist: String?
        var album: String?
        if let b = ytDig(r, ["navigationEndpoint", "browseEndpoint"]) as? [String: Any] {
            let id = ytString(b["browseId"])
            let page = ytString(ytDig(b, ["browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig", "pageType"]))
            if page == "MUSIC_PAGE_TYPE_ALBUM" || (page == nil && (id?.hasPrefix("MPRE") ?? false)) {
                album = id
            } else if page == "MUSIC_PAGE_TYPE_ARTIST" || page == "MUSIC_PAGE_TYPE_USER_CHANNEL" || (page == nil && (id?.hasPrefix("UC") ?? false)) {
                artist = id
            }
        }
        out.append(YTRun(text: text, artistId: artist, albumId: album))
    }
    return out
}

/// The largest picture in a thumbnail renderer.
func ytThumb(_ v: Any?) -> String? {
    let list = ytDig(v, ["musicThumbnailRenderer", "thumbnail", "thumbnails"])
        ?? ytDig(v, ["croppedSquareThumbnailRenderer", "thumbnail", "thumbnails"])
        ?? ytDig(v, ["thumbnails"])
        ?? ytDig(v, ["thumbnail", "thumbnails"])
    return ytThumbList(list)
}

func ytThumbList(_ list: Any?) -> String? {
    let l = ytList(list)
    guard let last = l.last, let url = ytString(ytDig(last, ["url"])) else { return nil }
    return url.hasPrefix("//") ? "https:\(url)" : url
}

/// The same Google picture at `size` px (they're resized on request).
func sizedArt(_ url: String?, _ size: Int) -> String {
    guard let url, !url.isEmpty else { return "" }
    if url.contains("googleusercontent.com") || url.contains("ggpht.com") {
        var out = url.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w\(size)-h\(size)", options: .regularExpression)
        out = out.replacingOccurrences(of: #"=s\d+"#, with: "=s\(size)", options: .regularExpression)
        return (out.contains("=w\(size)") || out.contains("=s\(size)")) ? out : "\(url)=w\(size)-h\(size)-l90-rj"
    }
    return url
}

private func ytIsYear(_ s: String) -> Bool { s.count == 4 && s.allSatisfy { $0.isNumber } }

private func ytIsDuration(_ s: String) -> Bool { s.range(of: #"^\d{1,2}(:\d{2}){1,2}$"#, options: .regularExpression) != nil }

private func ytEndsWith(_ s: String, _ a: String, _ b: String) -> Bool { s.hasSuffix(a) || s.hasSuffix(b) }

/// "182 songs" in a playlist's line about itself.
private func ytSongCount(_ line: String) -> Int? {
    guard let g = ytFirstGroup(#"([\d][\d,.]*)\s+(?:songs?|tracks?|videos?|episodes?)"#, in: line) else { return nil }
    return Int(g.replacingOccurrences(of: #"[,.]"#, with: "", options: .regularExpression))
}

/// The first capture group of `pattern` in `text`, or nil.
private func ytFirstGroup(_ pattern: String, in text: String) -> String? {
    guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    guard let m = re.firstMatch(in: text, range: range), m.numberOfRanges > 1,
          let r = Range(m.range(at: 1), in: text) else { return nil }
    return String(text[r])
}
