import SwiftUI

// MARK: - Discover tab: a signed-out YouTube Music client
//
// Everything here — the home feed, search, charts, moods & genres, new releases, artists, albums
// and playlists — comes from YouTube Music's own web API, called without an account (YouTubeMusic.swift).
// Tapping a song finds its audio address itself and streams it through the app's player; nothing is
// hosted by Erému. A song is only kept on the iPhone when you save it to your library (Downloads.swift).

private enum Phase: Equatable { case idle, loading, loaded, failed(String) }

struct DiscoverView: View {
    @EnvironmentObject var player: AudioPlayer

    @State private var query = ""
    @State private var home: YTHome?
    @State private var homePhase: Phase = .loading
    @State private var results: YTSearch?
    @State private var searchPhase: Phase = .idle
    /// The active search filter (a chip's params); nil is "All". `filterTitle` is the pill shown selected.
    @State private var filterParams: String?
    @State private var filterTitle = "All"
    /// The filter chips to show, kept from the most recent response that carried them, so the bar
    /// stays put as the user switches filters.
    @State private var chips: [YTSearchChip] = []

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searching: Bool { !trimmed.isEmpty }

    /// A search to run: the words and the active filter. The results task re-runs whenever either changes.
    private struct SearchRequest: Equatable { var q: String; var params: String? }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if searching { searchBody } else { homeBody }
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .navigationTitle("Discover")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Songs, artists, albums, playlists")
        .autocorrectionDisabled()
        .task { await loadHome() }
        .task(id: SearchRequest(q: trimmed, params: filterParams)) {
            await runSearch(trimmed, params: filterParams)
        }
        .onChange(of: trimmed) { _ in
            // A new query starts back at "All" and drops the old query's filter chips.
            filterParams = nil
            filterTitle = "All"
            chips = []
        }
    }

    // MARK: Home

    @ViewBuilder private var homeBody: some View {
        browseChips
        if let home {
            ForEach(home.shelves) { YTShelfView(shelf: $0) }
            sourceFootnote
        } else if case .failed(let message) = homePhase {
            DiscoverNotice(symbol: "wifi.exclamationmark", title: "Couldn't Load Music", detail: message) {
                Task { await loadHome(force: true) }
            }
        } else {
            LoadingBlock()
        }
    }

    private var browseChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                NavigationLink {
                    YTShelvesScreen(title: "Charts") { try await YTMusic.shared.charts() }
                } label: { Chip(title: "Charts", symbol: "chart.bar.fill") }
                NavigationLink {
                    YTShelvesScreen(title: "New Releases") { try await YTMusic.shared.newReleases() }
                } label: { Chip(title: "New Releases", symbol: "sparkles") }
                NavigationLink { YTMoodsScreen() } label: { Chip(title: "Moods & Genres", symbol: "guitars") }

                if let home {
                    ForEach(home.moods) { mood in
                        NavigationLink { YTMoodScreen(mood: mood) } label: { Chip(title: mood.title) }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var sourceFootnote: some View {
        Text("From YouTube Music, played here in Erému. Tap ••• on any song to save it to your library.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 4)
    }

    // MARK: Search

    @ViewBuilder private var searchBody: some View {
        if !chips.isEmpty { searchFilters }
        if let results {
            if results.top == nil && results.shelves.isEmpty {
                Text("No results for “\(trimmed)”" + (filterParams != nil ? " in \(filterTitle)" : ""))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 50)
            } else {
                if let top = results.top { YTTopResult(item: top) }
                ForEach(results.shelves) { shelf in
                    YTSearchShelf(shelf: shelf)
                }
            }
        } else if case .failed(let message) = searchPhase {
            DiscoverNotice(symbol: "wifi.exclamationmark", title: "Couldn't Search", detail: message) {
                Task { await runSearch(trimmed, params: filterParams, force: true) }
            }
        } else if searchPhase == .loading {
            LoadingBlock()
        }
    }

    /// Filter pills (All, Songs, Albums, Artists…) above the search results.
    private var searchFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                FilterPill(title: "All", active: filterParams == nil) {
                    filterParams = nil; filterTitle = "All"
                }
                ForEach(chips) { chip in
                    FilterPill(title: chip.title, active: filterParams != nil && filterTitle == chip.title) {
                        filterParams = chip.params; filterTitle = chip.title
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: Loading

    private func loadHome(force: Bool = false) async {
        if home != nil && !force { return }
        homePhase = .loading
        do {
            home = try await YTMusic.shared.home()
            homePhase = .loaded
        } catch {
            homePhase = .failed(ytExplain(error))
        }
    }

    private func runSearch(_ q: String, params: String?, force: Bool = false) async {
        guard !q.isEmpty else { results = nil; searchPhase = .idle; return }
        searchPhase = .loading
        if !force && params == nil {
            try? await Task.sleep(nanoseconds: 450_000_000) // wait for a pause in typing (filter taps are instant)
        }
        if Task.isCancelled || q != trimmed || params != filterParams { return }
        do {
            let found = try await YTMusic.shared.search(q, params: params)
            if Task.isCancelled || q != trimmed || params != filterParams { return }
            results = found
            if !found.chips.isEmpty { chips = found.chips }
            searchPhase = .loaded
        } catch {
            if Task.isCancelled || q != trimmed || params != filterParams { return }
            results = nil
            searchPhase = .failed(ytExplain(error))
        }
    }
}

// MARK: - Shelves and cards

/// A titled horizontal row of cards, as on Home.
struct YTShelfView: View {
    let shelf: YTShelf
    var body: some View {
        Shelf(title: shelf.title.isEmpty ? " " : shelf.title) {
            ForEach(shelf.items) { item in
                YTCardView(item: item)
            }
        }
    }
}

/// A card in a carousel: a song plays, everything else opens.
struct YTCardView: View {
    let item: YTItem
    @EnvironmentObject var player: AudioPlayer

    private var isArtist: Bool { item.kind == .artist }
    private var width: CGFloat { isArtist ? 112 : 150 }

    var body: some View {
        Group {
            switch item.kind {
            case .song, .video:
                Button { if let song = item.asSong { player.play([song]) } } label: { tile }
                    .buttonStyle(.plain)
            case .artist, .album, .playlist, .unknown:
                NavigationLink { ytDestination(item) } label: { tile }
                    .buttonStyle(.plain)
            }
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            WebCover(url: item.thumb.flatMap { URL(string: sizedArt($0, isArtist ? 300 : 400)) },
                     cornerRadius: 8, circle: isArtist, placeholder: ytPlaceholder(item))
                .frame(width: width, height: width)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.45))
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill").foregroundStyle(.white)
                    }
                }
            Text(item.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isCurrent ? Theme.accent : .primary)
                .lineLimit(1)
            if !cardSubtitle.isEmpty {
                Text(cardSubtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu { if item.playable { YTSongMenu(item: item) } }
    }

    private var isCurrent: Bool {
        guard let vid = item.videoId else { return false }
        return player.current?.id == "remote:ytmusic:\(vid)"
    }

    private var cardSubtitle: String {
        switch item.kind {
        case .song, .video: return item.artistNames.isEmpty ? item.subtitle : item.artistNames
        case .artist: return "Artist"
        default: return item.subtitle
        }
    }
}

// MARK: - Rows

/// One song: tap to play the shelf/list from here, with a ••• menu.
struct YTSongRow: View {
    let item: YTItem
    let queue: [YTItem]
    var number: Int? = nil

    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var downloader: Downloader

    private var songId: String? { item.videoId.map { "remote:ytmusic:\($0)" } }
    private var isCurrent: Bool { songId != nil && player.current?.id == songId }

    var body: some View {
        HStack(spacing: 12) {
            Button { playFromHere() } label: {
                HStack(spacing: 12) {
                    leading
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 16))
                            .foregroundStyle(isCurrent ? Theme.accent : .primary)
                            .lineLimit(1)
                        if number == nil, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if number != nil, let duration = item.duration {
                        Text(duration).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            savedBadge

            Menu { YTSongMenu(item: item) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .contextMenu { YTSongMenu(item: item) }
    }

    /// A small marker when this song is saved to the library or being saved.
    @ViewBuilder private var savedBadge: some View {
        if let vid = item.videoId {
            switch downloader.state(for: vid, in: library) {
            case .saved?:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.accent)
            case .downloading?:
                ProgressView().controlSize(.small)
            case .failed?:
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            case .none:
                EmptyView()
            }
        }
    }

    private var subtitle: String { item.artistNames.isEmpty ? item.subtitle : item.artistNames }

    @ViewBuilder private var leading: some View {
        if let number {
            Group {
                if isCurrent {
                    Image(systemName: player.isPlaying ? "waveform" : "pause.fill").foregroundStyle(Theme.accent)
                } else {
                    Text("\(number)").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 15))
            .frame(width: 28)
        } else {
            WebCover(url: item.thumb.flatMap { URL(string: sizedArt($0, 120)) }, cornerRadius: 5)
                .frame(width: 48, height: 48)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.45))
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill").foregroundStyle(.white)
                    }
                }
        }
    }

    private func playFromHere() {
        let songs = ytSongs(queue)
        let start = songs.firstIndex { $0.id == songId } ?? 0
        player.play(songs, startAt: start)
    }
}

/// An album, artist or playlist as a list row that opens its page.
struct YTItemRowLink: View {
    let item: YTItem
    var body: some View {
        NavigationLink { ytDestination(item) } label: {
            HStack(spacing: 14) {
                WebCover(url: item.thumb.flatMap { URL(string: sizedArt($0, 120)) },
                         cornerRadius: 5, circle: item.kind == .artist, placeholder: ytPlaceholder(item))
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).foregroundStyle(.primary).lineLimit(1)
                    Text(rowSubtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var rowSubtitle: String {
        let kind: String
        switch item.kind {
        case .album: kind = item.albumType ?? "Album"
        case .artist: kind = "Artist"
        case .playlist: kind = "Playlist"
        default: kind = ""
        }
        let extra = item.kind == .artist ? "" : item.artistNames
        return [kind, extra].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The big "Top result" card at the top of search.
struct YTTopResult: View {
    let item: YTItem
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        Group {
            if item.playable {
                Button { if let song = item.asSong { player.play([song]) } } label: { card }
                    .buttonStyle(.plain)
            } else {
                NavigationLink { ytDestination(item) } label: { card }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .contextMenu { if item.playable { YTSongMenu(item: item) } }
    }

    private var card: some View {
        HStack(spacing: 14) {
            WebCover(url: item.thumb.flatMap { URL(string: sizedArt($0, 240)) },
                     cornerRadius: 10, circle: item.kind == .artist, placeholder: ytPlaceholder(item))
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(kindWord).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(item.title).font(.title3.bold()).foregroundStyle(.primary).lineLimit(2)
                if !item.artistNames.isEmpty {
                    Text(item.artistNames).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: item.playable ? "play.circle.fill" : "chevron.right")
                .font(.system(size: item.playable ? 30 : 15, weight: .semibold))
                .foregroundStyle(item.playable ? Theme.accent : Color(uiColor: .tertiaryLabel))
        }
        .padding(14)
        .background(Theme.buttonFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }

    private var kindWord: String {
        switch item.kind {
        case .song: return "SONG"
        case .video: return "VIDEO"
        case .album: return (item.albumType ?? "ALBUM").uppercased()
        case .artist: return "ARTIST"
        case .playlist: return "PLAYLIST"
        case .unknown: return "RESULT"
        }
    }
}

/// A search shelf: songs/videos become a track list, everything else a list of links.
struct YTSearchShelf: View {
    let shelf: YTShelf
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !shelf.title.isEmpty {
                Text(shelf.title).font(.title3.bold()).padding(.horizontal, 20)
            }
            let playable = shelf.items.filter { $0.playable }
            ForEach(shelf.items) { item in
                if item.kind == .song || item.kind == .video {
                    YTSongRow(item: item, queue: playable)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 5)
                } else {
                    YTItemRowLink(item: item)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 5)
                }
            }
        }
    }
}

// MARK: - Vertical track list (album, playlist, artist songs)

struct YTTrackList: View {
    let items: [YTItem]
    var numbered = false

    var body: some View {
        let playable = items.filter { $0.playable }
        VStack(spacing: 0) {
            ForEach(Array(playable.enumerated()), id: \.element.id) { i, item in
                YTSongRow(item: item, queue: playable, number: numbered ? i + 1 : nil)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
                if i < playable.count - 1 {
                    Divider().padding(.leading, numbered ? 56 : 80)
                }
            }
        }
    }
}

// MARK: - Song menu (shared by rows and cards)

struct YTSongMenu: View {
    let item: YTItem
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var downloader: Downloader
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let song = item.asSong {
            Button { player.playNext([song]) } label: { Label("Play Next", systemImage: "text.insert") }
            Button { player.addToQueue([song]) } label: { Label("Play Last", systemImage: "text.append") }
        }
        if let vid = item.videoId {
            Divider()
            switch downloader.state(for: vid, in: library) {
            case .saved?:
                Label("In Library", systemImage: "checkmark.circle.fill")
            case .downloading?:
                Label("Saving…", systemImage: "arrow.down.circle")
            default:
                Button { downloader.save(item, into: library) } label: {
                    Label("Save to Library", systemImage: "arrow.down.to.line")
                }
            }
        }
        if let vid = item.videoId {
            Button {
                Task { @MainActor in
                    if let items = try? await YTMusic.shared.radio(vid) {
                        let songs = ytSongs(items)
                        if !songs.isEmpty { player.play(songs) }
                    }
                }
            } label: { Label("Start Radio", systemImage: "dot.radiowaves.left.and.right") }
            if let url = URL(string: "https://music.youtube.com/watch?v=\(vid)") {
                Button { openURL(url) } label: { Label("Open in YouTube Music", systemImage: "safari") }
            }
        }
    }
}

// MARK: - Artist

struct YTArtistView: View {
    let id: String
    @State private var artist: YTArtist?
    @State private var phase: Phase = .loading
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if let artist {
                    header(artist)
                    if !artist.songs.isEmpty {
                        Text("Songs").font(.title3.bold()).padding(.horizontal, 20)
                        YTTrackList(items: artist.songs)
                    }
                    ForEach(artist.shelves) { YTShelfView(shelf: $0) }
                } else if case .failed(let message) = phase {
                    DiscoverNotice(symbol: "wifi.exclamationmark", title: "Couldn't Load Artist", detail: message) {
                        Task { await load() }
                    }
                } else {
                    LoadingBlock()
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(artist?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { if artist == nil { await load() } }
    }

    private func header(_ a: YTArtist) -> some View {
        VStack(spacing: 12) {
            WebCover(url: a.thumb.flatMap { URL(string: sizedArt($0, 480)) }, circle: true, placeholder: Theme.singerSymbol)
                .frame(width: 180, height: 180)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            Text(a.name).font(.title2.bold()).multilineTextAlignment(.center)
            if let listeners = a.listeners ?? a.subscribers {
                Text(listeners).font(.footnote).foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                if a.shuffleId != nil {
                    headerButton("Shuffle", symbol: "shuffle") { playWatch(a.shuffleId) }
                }
                if a.radioId != nil {
                    headerButton("Radio", symbol: "dot.radiowaves.left.and.right") { playWatch(a.radioId) }
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    private func headerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Theme.buttonFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func playWatch(_ playlistId: String?) {
        guard let playlistId else { return }
        Task { @MainActor in
            if let items = try? await YTMusic.shared.watchPlaylist(playlistId) {
                let songs = ytSongs(items)
                if !songs.isEmpty { player.play(songs) }
            }
        }
    }

    private func load() async {
        phase = .loading
        do { artist = try await YTMusic.shared.artist(id); phase = .loaded }
        catch { phase = .failed(ytExplain(error)) }
    }
}

// MARK: - Album

struct YTAlbumView: View {
    let browseId: String
    var fallback: YTItem?
    @State private var album: YTAlbum?
    @State private var phase: Phase = .loading
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var downloader: Downloader

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if let album {
                    YTTrackList(items: album.tracks, numbered: true)
                    footnote
                    ForEach(album.more) { YTShelfView(shelf: $0) }
                } else if case .failed(let message) = phase {
                    DiscoverNotice(symbol: "wifi.exclamationmark", title: "Couldn't Load Album", detail: message) {
                        Task { await load() }
                    }
                } else {
                    LoadingBlock()
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(album?.title ?? fallback?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let album, !album.tracks.isEmpty {
                Button { downloader.saveAll(album.tracks, into: library) } label: {
                    Image(systemName: "arrow.down.to.line")
                }
                .accessibilityLabel("Save album to Library")
            }
        }
        .task { if album == nil { await load() } }
    }

    @ViewBuilder private var header: some View {
        let title = album?.title ?? fallback?.title ?? ""
        let thumb = album?.thumb ?? fallback?.thumb
        let artist = album?.artists.first?.name ?? fallback?.artistNames ?? ""
        let caption = [album?.type, album?.year].compactMap { $0 }.joined(separator: " · ")
        VStack(spacing: 8) {
            WebCover(url: thumb.flatMap { URL(string: sizedArt($0, 500)) }, cornerRadius: 10, placeholder: Theme.albumSymbol)
                .frame(width: 230, height: 230)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                .padding(.bottom, 6)
            Text(title).font(.title3.bold()).multilineTextAlignment(.center)
            if let first = album?.artists.first {
                NavigationLink { YTArtistView(id: first.id) } label: {
                    Text(first.name).font(.title3).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .disabled(first.id.isEmpty)
            } else if !artist.isEmpty {
                Text(artist).font(.title3).foregroundStyle(Theme.accent)
            }
            if !caption.isEmpty {
                Text(caption.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            if let album {
                PlayShuffleButtons(songs: ytSongs(album.tracks)).padding(.top, 10).padding(.horizontal, 20)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    @ViewBuilder private var footnote: some View {
        if let album {
            VStack(alignment: .leading, spacing: 4) {
                if !album.info.isEmpty { Text(album.info) }
                if !album.description.isEmpty { Text(album.description).lineLimit(6) }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
        }
    }

    private func load() async {
        phase = .loading
        do { album = try await YTMusic.shared.album(browseId); phase = .loaded }
        catch { phase = .failed(ytExplain(error)) }
    }
}

// MARK: - Playlist

struct YTPlaylistView: View {
    let id: String
    var fallback: YTItem?
    @State private var playlist: YTPlaylist?
    @State private var phase: Phase = .loading
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var downloader: Downloader

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if let playlist {
                    YTTrackList(items: playlist.tracks)
                    if !playlist.description.isEmpty {
                        Text(playlist.description)
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                    }
                } else if case .failed(let message) = phase {
                    DiscoverNotice(symbol: "wifi.exclamationmark", title: "Couldn't Load Playlist", detail: message) {
                        Task { await load() }
                    }
                } else {
                    LoadingBlock()
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(playlist?.title ?? fallback?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let playlist, !playlist.tracks.isEmpty {
                Button { downloader.saveAll(playlist.tracks, into: library) } label: {
                    Image(systemName: "arrow.down.to.line")
                }
                .accessibilityLabel("Save playlist to Library")
            }
        }
        .task { if playlist == nil { await load() } }
    }

    @ViewBuilder private var header: some View {
        let title = playlist?.title ?? fallback?.title ?? ""
        let thumb = playlist?.thumb ?? fallback?.thumb
        let info = playlist?.info ?? ""
        VStack(spacing: 8) {
            WebCover(url: thumb.flatMap { URL(string: sizedArt($0, 500)) }, cornerRadius: 10, placeholder: Theme.ensembleSymbol)
                .frame(width: 230, height: 230)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                .padding(.bottom, 6)
            Text(title).font(.title3.bold()).multilineTextAlignment(.center)
            if let author = playlist?.author, !author.isEmpty {
                Text(author).font(.subheadline).foregroundStyle(.secondary)
            }
            if !info.isEmpty {
                Text(info).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            if let playlist, !playlist.tracks.isEmpty {
                PlayShuffleButtons(songs: ytSongs(playlist.tracks)).padding(.top, 10).padding(.horizontal, 20)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    private func load() async {
        phase = .loading
        do { playlist = try await YTMusic.shared.playlist(id); phase = .loaded }
        catch { phase = .failed(ytExplain(error)) }
    }
}

// MARK: - Shelves page (Charts, New Releases, a mood/genre)

struct YTShelvesScreen: View {
    let title: String
    let load: () async throws -> [YTShelf]
    @State private var shelves: [YTShelf] = []
    @State private var phase: Phase = .loading

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if !shelves.isEmpty {
                    ForEach(shelves) { YTShelfView(shelf: $0) }
                } else if case .failed(let message) = phase {
                    DiscoverNotice(symbol: "wifi.exclamationmark", title: "Couldn't Load", detail: message) {
                        Task { await run() }
                    }
                } else {
                    LoadingBlock()
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if shelves.isEmpty { await run() } }
    }

    private func run() async {
        phase = .loading
        do { shelves = try await load(); phase = .loaded }
        catch { phase = .failed(ytExplain(error)) }
    }
}

struct YTMoodScreen: View {
    let mood: YTMood
    var body: some View {
        YTShelvesScreen(title: mood.title) {
            try await YTMusic.shared.shelvesPage(mood.browseId, params: mood.params)
        }
    }
}

// MARK: - Moods & genres

struct YTMoodsScreen: View {
    @State private var groups: [(String, [YTMood])] = []
    @State private var phase: Phase = .loading
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if !groups.isEmpty {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        Text(group.0).font(.title3.bold()).padding(.horizontal, 20)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(group.1) { mood in
                                NavigationLink { YTMoodScreen(mood: mood) } label: { MoodTile(mood: mood) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                } else if case .failed(let message) = phase {
                    DiscoverNotice(symbol: "wifi.exclamationmark", title: "Couldn't Load", detail: message) {
                        Task { await run() }
                    }
                } else {
                    LoadingBlock()
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("Moods & Genres")
        .navigationBarTitleDisplayMode(.inline)
        .task { if groups.isEmpty { await run() } }
    }

    private func run() async {
        phase = .loading
        do { groups = try await YTMusic.shared.moods(); phase = .loaded }
        catch { phase = .failed(ytExplain(error)) }
    }
}

private struct MoodTile: View {
    let mood: YTMood
    var body: some View {
        Text(mood.title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(stripe, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var stripe: Color {
        guard let c = mood.color else { return Color(white: 0.3) }
        return Color(red: Double((c >> 16) & 0xFF) / 255, green: Double((c >> 8) & 0xFF) / 255, blue: Double(c & 0xFF) / 255)
            .opacity(0.85)
    }
}

// MARK: - Small shared pieces

/// A search filter pill; the active one is filled with the accent colour.
struct FilterPill: View {
    let title: String
    let active: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? Color.black : Color.primary)
                .padding(.horizontal, 15)
                .padding(.vertical, 8)
                .background(active ? Theme.accent : Theme.buttonFill, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct Chip: View {
    let title: String
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
            Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.buttonFill, in: Capsule())
    }
}

struct WebCover: View {
    let url: URL?
    var cornerRadius: CGFloat = 6
    var circle: Bool = false
    var placeholder: String = Theme.drumSymbol

    @State private var image: UIImage?
    private var radius: CGFloat { circle ? 500 : cornerRadius }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ArtworkPlaceholder(symbol: placeholder)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = ArtworkLoader.shared.cached(at: url) { image = hit; return }
            image = nil
            image = await ArtworkLoader.shared.image(at: url)
        }
    }
}

private struct LoadingBlock: View {
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
    }
}

struct DiscoverNotice: View {
    let symbol: String
    let title: String
    let detail: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.secondary)
            Text(title).font(.title3.bold())
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again", action: retry)
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 48)
    }
}

// MARK: - Helpers

/// The page a non-song item opens.
@ViewBuilder func ytDestination(_ item: YTItem) -> some View {
    switch item.kind {
    case .artist:
        YTArtistView(id: item.itemID)
    case .playlist:
        YTPlaylistView(id: item.playlistId ?? item.itemID, fallback: item)
    default:
        YTAlbumView(browseId: item.itemID, fallback: item)
    }
}

/// The app's own glyph to stand in for missing artwork, by kind.
func ytPlaceholder(_ item: YTItem) -> String {
    switch item.kind {
    case .artist: return Theme.singerSymbol
    case .album: return Theme.albumSymbol
    case .playlist: return Theme.ensembleSymbol
    default: return Theme.drumSymbol
    }
}

func ytExplain(_ error: Error) -> String {
    if error is YTBotCheck {
        return "YouTube Music is asking this app to prove it isn't a bot. Give it a few minutes and try again."
    }
    if let urlError = error as? URLError {
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return "Your iPhone isn't connected to the internet."
        case .timedOut:
            return "YouTube Music took too long to answer."
        default:
            break
        }
    }
    if let described = (error as? LocalizedError)?.errorDescription { return described }
    return "Something went wrong talking to YouTube Music."
}
