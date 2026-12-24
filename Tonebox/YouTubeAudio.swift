import Foundation
import CommonCrypto

// Discover's audio lookup: a song's sound from YouTube Music, found by Erému itself. Ported from
// VyseTV's Dart lookup, which in turn took the plain-request part of Metrolist's InnerTube library.
//
// Two signed-out fallbacks follow the YouTube clients, for when they come up empty: Piped (a public
// YouTube frontend that resolves the SAME video id to audio for us) and then JioSaavn (a different
// catalogue, so the song is found again by name). No account, no key, nothing hosted by Erému.
//
// What it does: asks /youtubei/v1/player as a few of YouTube's own clients — the ones that answer
// with a song's sound as a plain https address, with no proof-of-origin token and no player script
// to run on the address — then returns the best audio-only stream. AVPlayer can't play Opus in
// WebM, so unlike the original this always asks for AAC in MP4 (itag 140 and friends), and falls
// back to IOS_PRODUCER's progressive MP4 (a low-res video with its sound) only when that's all
// there is.
//
// Not done, on purpose: proof-of-origin tokens and the WebView that makes them, the player script
// for signature-protected addresses, and SABR. A "confirm you're not a bot" answer ends the lookup.

/// A song's sound as found: its address, the user agent to fetch it with (nil: none needed), when
/// YouTube stops serving it, and which format it is.
struct YTAudioFound: Sendable {
    let url: URL
    let userAgent: String?
    let expires: Date?
    let itag: Int
    let mimeType: String
    let client: String
}

/// YouTube asked to confirm this device is not a bot: nothing more is asked for the song.
struct YTBotCheck: LocalizedError {
    let reason: String
    var errorDescription: String? { "YouTube asked to confirm this isn't a bot." }
}

/// One of YouTube's clients, as the lookup presents itself.
struct YTClient {
    let key: String
    let name: String
    let version: String
    let id: Int
    let userAgent: String
    var osName: String?
    var osVersion: String?
    var deviceMake: String?
    var deviceModel: String?
    var platform: String?
    var musicEndpoint = false
    var needsVisitor = false
    var acceptsAnyStatus = false
    var mediaNeedsAgent = true

    var host: String { musicEndpoint ? "music.youtube.com" : "www.youtube.com" }

    func body(videoId: String, visitor: String?) -> [String: Any] {
        var client: [String: Any] = ["gl": "US", "hl": "en"]
        client["clientName"] = name
        client["clientVersion"] = version
        if let osName { client["osName"] = osName }
        if let osVersion { client["osVersion"] = osVersion }
        if let deviceMake { client["deviceMake"] = deviceMake }
        if let deviceModel { client["deviceModel"] = deviceModel }
        if let platform { client["platform"] = platform }
        if let visitor { client["visitorData"] = visitor }
        var body: [String: Any] = [
            "context": ["client": client],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
        ]
        if !musicEndpoint { body["videoCheckOk"] = true }
        return body
    }

    func headers(visitor: String?) -> [String: String] {
        var h: [String: String] = [
            "Content-Type": "application/json",
            "X-Goog-Api-Format-Version": "1",
            "X-YouTube-Client-Name": "\(id)",
            "X-YouTube-Client-Version": version,
            "Origin": "https://\(host)",
            "X-Origin": "https://\(host)",
            "Referer": "https://\(host)/",
            "Accept-Language": "en-US,en;q=0.9",
            "User-Agent": userAgent,
        ]
        if let visitor { h["X-Goog-Visitor-Id"] = visitor }
        return h
    }
}

/// Erému's own lookup of a song's sound (see the top of the file). An actor so the visitor id and
/// the short cache are safe to touch from the player and any screen.
actor YouTubeAudio {
    static let shared = YouTubeAudio()

    /// The clients, in the order they're asked. VISIONOS 0.1 answers only with a visitor id and is
    /// skipped when none could be had; IOS_PRODUCER (a 360p video with its sound) is the last resort.
    private static let clients: [YTClient] = [
        YTClient(key: "VISIONOS_0_1", name: "VISIONOS", version: "0.1", id: 101,
                 userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
                 osName: "VISION_OS", osVersion: "1.3", deviceMake: "Apple", deviceModel: "RealityDevice14,1",
                 platform: "MOBILE", musicEndpoint: true, needsVisitor: true, acceptsAnyStatus: true, mediaNeedsAgent: false),
        YTClient(key: "VISIONOS", name: "VISIONOS", version: "1.02", id: 101,
                 userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                 osName: "visionOS", osVersion: "26.5.23O471", deviceMake: "Apple", deviceModel: "RealityDevice17,1",
                 musicEndpoint: true, mediaNeedsAgent: false),
        YTClient(key: "IOS_PRODUCER", name: "IOS_PRODUCER", version: "0.10", id: 92,
                 userAgent: "com.google.ios.youtubeproducer/0.10 (iPhone16,2; U; CPU iOS 18_6_2 like Mac OS X;)",
                 osName: "iPhone", osVersion: "18.6.2.22G100", deviceMake: "Apple", deviceModel: "iPhone16,2"),
    ]

    // MARK: The visitor id

    private var visitor: String?
    private var visitorAt = Date.distantPast
    private var visitorFailedAt = Date.distantPast

    /// The visitor id YouTube gives any browser that opens it, kept for twelve hours.
    private func visitorId() async -> String? {
        let now = Date()
        if let visitor, now.timeIntervalSince(visitorAt) < 12 * 3600 { return visitor }
        if now.timeIntervalSince(visitorFailedAt) < 30 { return visitor }
        if let v = await Self.fetchVisitor() {
            visitor = v
            visitorAt = Date()
        } else {
            visitorFailedAt = Date()
        }
        return visitor
    }

    private static let webAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"

    private static func fetchVisitor() async -> String? {
        if let (status, text) = try? await send("GET", URL(string: "https://www.youtube.com/sw.js_data")!,
                                                ["User-Agent": webAgent, "Accept": "application/json,text/plain,*/*"], nil, 5),
           status == 200, let v = visitorFromSwData(text) {
            return v
        }
        if let (status, page) = try? await send("GET", URL(string: "https://music.youtube.com/")!,
                                                ["User-Agent": webAgent, "Accept-Language": "en-US,en;q=0.9"], nil, 10),
           status == 200 {
            return visitorFromPage(page)
        }
        return nil
    }

    /// The visitor id in YouTube's sw.js_data answer: JSON after its first line, at [0][2][0][0][13].
    private static func visitorFromSwData(_ text: String) -> String? {
        guard let nl = text.firstIndex(of: "\n") else { return nil }
        let json = String(text[text.index(after: nl)...])
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data),
              let v = ytDig(root, [0, 2, 0, 0, 13]) as? String, !v.isEmpty else { return nil }
        return v
    }

    /// The visitor id in a YouTube Music page.
    private static func visitorFromPage(_ page: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #""(?:VISITOR_DATA|visitorData)"\s*:\s*"([^"]+)""#) else { return nil }
        let range = NSRange(page.startIndex..., in: page)
        guard let m = re.firstMatch(in: page, range: range), let r = Range(m.range(at: 1), in: page) else { return nil }
        return String(page[r])
    }

    // MARK: The lookup

    private var found: [String: YTAudioFound] = [:]

    /// Forgets what was found for `videoId`: its address broke, and the next ask must be fresh.
    func forget(_ videoId: String) { found.removeValue(forKey: videoId) }

    /// `videoId`'s sound, or nil when nothing had an address for it. `title`/`artist`/`durationSeconds`
    /// are the song as the catalogue named it, used only to match it on JioSaavn. Throws `YTBotCheck`
    /// when YouTube asked to confirm this isn't a bot and the fallbacks had nothing either. `fresh`:
    /// never from the cache.
    func find(videoId: String, title: String? = nil, artist: String? = nil,
              durationSeconds: Double? = nil, fresh: Bool = false) async throws -> YTAudioFound? {
        if !fresh, let kept = found[videoId],
           kept.expires == nil || Date() < kept.expires!.addingTimeInterval(-10) {
            return kept
        }
        found.removeValue(forKey: videoId)
        let deadline = Date().addingTimeInterval(25)

        // 1) YouTube's own clients. A bot check doesn't end the search: the fallbacks don't use them,
        // so it's only raised if they come up empty too.
        var botCheck: Error?
        var id: String?
        var idAsked = false
        for client in Self.clients {
            if Date() > deadline { break }
            if client.needsVisitor {
                if !idAsked { idAsked = true; id = await visitorId() }
                if id == nil { continue }
            }
            do {
                if let r = try await ask(client, videoId: videoId, visitor: client.needsVisitor ? id : nil) {
                    return remember(r, for: videoId)
                }
            } catch let bot as YTBotCheck {
                botCheck = bot
                break
            }
        }

        // 2) Piped: the same video, resolved by a public Piped instance instead.
        if Date() < deadline, let r = await askPiped(videoId: videoId) {
            return remember(r, for: videoId)
        }

        // 3) JioSaavn: a different catalogue, so the song is found again by name.
        if Date() < deadline, let title, !title.isEmpty,
           let r = await askJioSaavn(title: title, artist: artist, durationSeconds: durationSeconds) {
            return remember(r, for: videoId)
        }

        if let botCheck { throw botCheck }
        return nil
    }

    private func remember(_ result: YTAudioFound, for videoId: String) -> YTAudioFound {
        found[videoId] = result
        if found.count > 64, let first = found.keys.first { found.removeValue(forKey: first) }
        return result
    }

    /// One client's answer for `videoId`: its sound, or nil to ask the next one.
    private func ask(_ client: YTClient, videoId: String, visitor: String?) async throws -> YTAudioFound? {
        guard let url = URL(string: "https://\(client.host)/youtubei/v1/player?prettyPrint=false") else { return nil }
        let body = try? JSONSerialization.data(withJSONObject: client.body(videoId: videoId, visitor: visitor))
        guard let (status, text) = try? await Self.send("POST", url, client.headers(visitor: visitor), body, 8) else {
            return nil
        }
        guard status == 200 else { return nil }
        return try Self.readAnswer(client, videoId: videoId, text: text)
    }

    // MARK: Reading the answer (pure)

    /// What `client`'s answer `text` for `videoId` gives: its sound, nil for nothing usable (the
    /// next client is asked), or throws `YTBotCheck`.
    static func readAnswer(_ client: YTClient, videoId: String, text: String, now: Date = Date()) throws -> YTAudioFound? {
        guard let data = text.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let playability = j["playabilityStatus"] as? [String: Any]
        let status = (playability?["status"] as? String) ?? ""
        let reason = (playability?["reason"] as? String) ?? ""
        if isBotCheck(status: status, reason: reason) { throw YTBotCheck(reason: reason) }
        if status != "OK" && !client.acceptsAnyStatus { return nil }

        // An answer for another song, or one under DRM, is not this song's.
        if let details = j["videoDetails"] as? [String: Any],
           let got = details["videoId"] as? String, got != videoId { return nil }
        if text.range(of: #""(?:contentProtection|drmFamilies|drmParams|licenseInfos|widevine|fairplay|playready)""#,
                      options: [.regularExpression, .caseInsensitive]) != nil { return nil }

        guard let streaming = j["streamingData"] as? [String: Any] else { return nil }
        let adaptive = streaming["adaptiveFormats"] as? [Any] ?? []
        guard let picked = pickAudio(adaptive) ?? progressive(streaming["formats"]),
              let raw = picked["url"] as? String else { return nil }

        let address = "\(raw)&cpn=\(playbackNonce())"
        guard let url = URL(string: address) else { return nil }
        return YTAudioFound(
            url: url,
            userAgent: client.mediaNeedsAgent ? client.userAgent : nil,
            expires: expiryOf(address, streaming["expiresInSeconds"], now: now),
            itag: ytInt(picked["itag"]) ?? -1,
            mimeType: (picked["mimeType"] as? String) ?? "",
            client: client.key)
    }

    /// YouTube's "Sign in to confirm you're not a bot".
    static func isBotCheck(status: String, reason: String) -> Bool {
        guard status == "LOGIN_REQUIRED" else { return false }
        return reason.range(of: #"\bbot\b|confirm you(?:'|’)?re not"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The best audio-only AAC-in-MP4 format with a plain, playable address. AVPlayer can't play
    /// Opus in WebM, so WebM is never chosen (the original player could).
    static func pickAudio(_ formats: [Any]) -> [String: Any]? {
        let audio: [[String: Any]] = formats.compactMap { f in
            guard let f = f as? [String: Any], f["width"] == nil,
                  let mime = f["mimeType"] as? String, mime.hasPrefix("audio/mp4"),
                  let url = f["url"] as? String, playableAddress(url) else { return nil }
            return f
        }
        guard !audio.isEmpty else { return nil }
        // Prefer the file's original-language track where it says which.
        let originals = audio.filter { f in
            (f["audioTrack"] as? [String: Any])?["audioIsDefault"] as? Bool == true
        }
        let pool = originals.isEmpty ? audio : originals
        return pool.max { score($0) < score($1) }
    }

    /// Metrolist's score for a sound format: two channels over others, then bitrate and sample rate.
    static func score(_ f: [String: Any]) -> Int {
        let channels = ytInt(f["audioChannels"])
        let channelBonus = channels == 2 ? 50000 : (channels == 1 ? 0 : 25000)
        let bitrate = ytInt(f["bitrate"]) ?? 0
        let rate = ytInt(f["audioSampleRate"]) ?? 0
        return channelBonus + bitrate + min(max(rate, 0), 48000) / 10
    }

    /// A video with its sound (`formats`), the one with the highest bitrate (IOS_PRODUCER's MP4).
    static func progressive(_ formats: Any?) -> [String: Any]? {
        var top: [String: Any]?
        for case let f as [String: Any] in (formats as? [Any] ?? []) {
            guard f["width"] != nil, f["audioSampleRate"] != nil,
                  let url = f["url"] as? String, playableAddress(url) else { continue }
            if top == nil || (ytInt(f["bitrate"]) ?? 0) > (ytInt(top?["bitrate"]) ?? 0) { top = f }
        }
        return top
    }

    /// An address the player can be given as it is: https on YouTube's own servers, its
    /// /videoplayback, with no `n` still to transform (that would need YouTube's player script).
    static func playableAddress(_ url: String) -> Bool {
        guard let u = URLComponents(string: url), u.scheme == "https",
              let host = u.host, (host.hasSuffix(".googlevideo.com") || host.hasSuffix(".youtube.com")),
              u.path == "/videoplayback" else { return false }
        return !(u.queryItems ?? []).contains { $0.name == "n" }
    }

    /// When `url` stops being served: the earliest of its `expire`, an `/expire/<n>/` in its path,
    /// and `inSeconds` from `now`.
    static func expiryOf(_ url: String, _ inSeconds: Any?, now: Date) -> Date? {
        var times: [Date] = []
        let comps = URLComponents(string: url)
        if let e = (comps?.queryItems?.first { $0.name == "expire" }?.value).flatMap({ Int($0) }) {
            times.append(Date(timeIntervalSince1970: TimeInterval(e)))
        }
        if let path = comps?.path,
           let g = firstGroup(#"/expire/(\d+)(?:/|$)"#, in: path), let pe = Int(g) {
            times.append(Date(timeIntervalSince1970: TimeInterval(pe)))
        }
        if let s = ytInt(inSeconds), s > 0 { times.append(now.addingTimeInterval(TimeInterval(s))) }
        return times.min()
    }

    private static func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private static let nonceLetters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    /// A playback nonce (`cpn`), sixteen letters, as every YouTube player adds to an address.
    static func playbackNonce() -> String {
        String((0..<16).map { _ in nonceLetters.randomElement()! })
    }

    private static func send(_ method: String, _ url: URL, _ headers: [String: String], _ body: Data?, _ seconds: TimeInterval) async throws -> (Int, String) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = seconds
        request.httpBody = body
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (status, String(decoding: data, as: UTF8.self))
    }

    // MARK: - Fallback 1: Piped (the same video, resolved by a public Piped instance)

    private var pipedApis: [String] = []
    private var pipedApisAt = Date.distantPast

    /// A seed list for when the public instance list can't be fetched. Instances come and go.
    private static let pipedSeed = [
        "https://pipedapi.kavin.rocks",
        "https://pipedapi.adminforge.de",
        "https://api.piped.private.coffee",
        "https://pipedapi.reallyaweso.me",
    ]

    /// Public Piped API instances, freshest first, kept for twelve hours.
    private func pipedInstances() async -> [String] {
        if !pipedApis.isEmpty, Date().timeIntervalSince(pipedApisAt) < 12 * 3600 { return pipedApis }
        var apis = Self.pipedSeed
        if let (status, text) = try? await Self.send("GET", URL(string: "https://piped-instances.kavin.rocks/")!,
                                                     ["User-Agent": Self.webAgent, "Accept": "application/json"], nil, 6),
           status == 200, let data = text.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let fetched = arr.compactMap { ($0["api_url"] as? String)?.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("https://") }
            if !fetched.isEmpty { apis = fetched }
        }
        pipedApis = apis
        pipedApisAt = Date()
        return apis
    }

    /// `videoId`'s sound from a Piped instance. Tries a few; moves the one that answered to the
    /// front so it's asked first next time.
    private func askPiped(videoId: String) async -> YTAudioFound? {
        let apis = await pipedInstances()
        for api in apis.prefix(4) {
            guard let url = URL(string: "\(api)/streams/\(videoId)"),
                  let (status, text) = try? await Self.send("GET", url, ["User-Agent": Self.webAgent, "Accept": "application/json"], nil, 6),
                  status == 200, let data = text.data(using: .utf8),
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if j["error"] != nil || (j["livestream"] as? Bool == true) { continue }
            guard let picked = Self.pickPipedAudio(j["audioStreams"]),
                  let raw = picked["url"] as? String, raw.hasPrefix("https://"), let streamURL = URL(string: raw) else { continue }
            if let idx = pipedApis.firstIndex(of: api), idx != 0 {
                pipedApis.remove(at: idx)
                pipedApis.insert(api, at: 0)
            }
            return YTAudioFound(url: streamURL, userAgent: nil,
                                expires: Self.expiryOf(raw, nil, now: Date()) ?? Date().addingTimeInterval(1800),
                                itag: ytInt(picked["itag"]) ?? -1,
                                mimeType: (picked["mimeType"] as? String) ?? "audio/mp4",
                                client: "piped")
        }
        return nil
    }

    /// The best AAC-in-MP4 audio stream from a Piped `/streams` answer (AVPlayer can't play Opus).
    private static func pickPipedAudio(_ streams: Any?) -> [String: Any]? {
        let list = (streams as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        let mp4 = list.filter { ($0["mimeType"] as? String)?.hasPrefix("audio/mp4") == true || ($0["format"] as? String) == "M4A" }
        guard !mp4.isEmpty else { return nil }
        return mp4.max { (ytInt($0["bitrate"]) ?? 0) < (ytInt($1["bitrate"]) ?? 0) }
    }

    // MARK: - Fallback 2: JioSaavn (a different catalogue, matched by name)

    /// JioSaavn's audio for the song named `title` by `artist`. Conservative: a weak match is
    /// dropped rather than played, so the wrong song never comes back.
    private func askJioSaavn(title: String, artist: String?, durationSeconds: Double?) async -> YTAudioFound? {
        let query = [title, artist ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), !q.isEmpty,
              let url = URL(string: "https://www.jiosaavn.com/api.php?__call=search.getResults&_format=json&_marshmallow=true&api_version=4&ctx=web6dot0&n=20&p=1&q=\(q)"),
              let (status, text) = try? await Self.send("GET", url,
                                                        ["User-Agent": Self.webAgent, "Accept": "application/json", "Referer": "https://www.jiosaavn.com/"], nil, 6),
              status == 200, let data = text.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let results = (j["results"] as? [Any]) ?? ytList(ytDig(j, ["results"]))
        guard let song = Self.bestJioMatch(results, title: title, artist: artist, durationSeconds: durationSeconds),
              let encrypted = Self.jioEncryptedURL(song),
              let media = Self.jioDecrypt(encrypted),
              let streamURL = URL(string: Self.jioUpgradeQuality(media)) else { return nil }
        return YTAudioFound(url: streamURL, userAgent: nil, expires: nil, itag: -1, mimeType: "audio/mp4", client: "jiosaavn")
    }

    private static func jioEncryptedURL(_ song: [String: Any]) -> String? {
        ytString(ytDig(song, ["more_info", "encrypted_media_url"])) ?? ytString(song["encrypted_media_url"])
    }

    /// The best JioSaavn result for the wanted song, or nil when none is close enough.
    private static func bestJioMatch(_ results: [Any], title: String, artist: String?, durationSeconds: Double?) -> [String: Any]? {
        let wantTitle = Set(jioNorm(title))
        guard !wantTitle.isEmpty else { return nil }
        let wantArtist = Set(jioNorm(artist ?? ""))
        var best: [String: Any]?
        var bestScore = 0.0
        for case let song as [String: Any] in results {
            let type = (song["type"] as? String) ?? "song"
            guard type == "song" else { continue }
            let candTitle = Set(jioNorm(ytString(song["title"]) ?? ytString(song["song"]) ?? ""))
            guard !candTitle.isEmpty else { continue }
            let titleCover = Double(wantTitle.intersection(candTitle).count) / Double(wantTitle.count)
            let candArtist = Set(jioNorm(jioArtist(song)))
            let artistOverlap = wantArtist.isEmpty ? 0 : Double(wantArtist.intersection(candArtist).count) / Double(wantArtist.count)
            var durScore = 0.0
            var durClose = false
            if let durationSeconds, durationSeconds > 0, let cd = jioDuration(song) {
                let diff = abs(cd - durationSeconds)
                durClose = diff <= 4
                durScore = max(0, 1 - diff / 15)
            }
            guard titleCover >= 0.6, artistOverlap > 0 || durClose || wantArtist.isEmpty else { continue }
            let score = titleCover + 0.5 * artistOverlap + 0.4 * durScore
            if score > bestScore { bestScore = score; best = song }
        }
        return best
    }

    private static func jioArtist(_ song: [String: Any]) -> String {
        ytString(ytDig(song, ["more_info", "artistMap", "primary_artists", 0, "name"]))
            ?? ytString(ytDig(song, ["more_info", "music"]))
            ?? ytString(song["subtitle"])
            ?? ""
    }

    private static func jioDuration(_ song: [String: Any]) -> Double? {
        if let d = ytInt(ytDig(song, ["more_info", "duration"])) ?? ytInt(song["duration"]) { return Double(d) }
        return nil
    }

    /// Lowercased, accent-folded word tokens, with featured-artist and "official/lyrics" noise and
    /// anything non-alphanumeric removed — so titles compare on their meaningful words.
    private static func jioNorm(_ s: String) -> [String] {
        var t = jioDecodeEntities(s).lowercased().folding(options: .diacriticInsensitive, locale: nil)
        t = t.replacingOccurrences(of: #"\((?:feat|ft|featuring|official|lyric|lyrics|audio|video|remaster|live|from)[^)]*\)"#,
                                   with: " ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
        return t.split(separator: " ").map(String.init).filter { $0.count > 1 || $0.first?.isNumber == true }
    }

    private static func jioDecodeEntities(_ s: String) -> String {
        var t = s
        for (k, v) in ["&amp;": "&", "&quot;": "\"", "&#039;": "'", "&#39;": "'", "&apos;": "'",
                       "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return t
    }

    /// JioSaavn serves a low quality by default; ask for 320 kbps, over https.
    private static func jioUpgradeQuality(_ url: String) -> String {
        var out = url.hasPrefix("http://") ? "https://" + String(url.dropFirst(7)) : url
        out = out.replacingOccurrences(of: #"_(?:12|48|96|160)\.mp4"#, with: "_320.mp4", options: .regularExpression)
        return out
    }

    /// Decrypts JioSaavn's `encrypted_media_url` (DES-ECB, the long-known fixed key) to a CDN address.
    private static func jioDecrypt(_ b64: String) -> String? {
        guard let cipher = Data(base64Encoded: b64), !cipher.isEmpty else { return nil }
        let key = Data("38346591".utf8)
        let cap = cipher.count + kCCBlockSizeDES
        var out = Data(count: cap)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            cipher.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmDES),
                            CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, key.count, nil,
                            inPtr.baseAddress, cipher.count,
                            outPtr.baseAddress, cap, &moved)
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), moved > 0, moved <= cap else { return nil }
        out.removeSubrange(moved..<cap)
        return String(data: out, encoding: .utf8)
    }
}
