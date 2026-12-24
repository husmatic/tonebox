import SwiftUI

// MARK: - Discover tab

/// Free music from the web: search, listen, and save what the artist lets you keep.
struct DiscoverView: View {
    enum Source: String, CaseIterable, Identifiable {
        case audius = "Audius"
        case archive = "Internet Archive"
        var id: String { rawValue }
    }

    @EnvironmentObject var library: MusicLibrary

    @State private var source: Source = .audius
    @State private var query = ""
    @State private var tracks: [RemoteTrack] = []      // Audius
    @State private var tracksQuery: String?            // the search `tracks` answers; nil: nothing loaded
    @State private var albums: [RemoteAlbum] = []      // Internet Archive
    @State private var albumsQuery: String?
    @State private var isLoading = false
    @State private var failure: String?

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isEmpty: Bool { source == .audius ? tracks.isEmpty : albums.isEmpty }

    var body: some View {
        let libraryIDs = Set(library.songs.map { $0.id })
        List {
            Picker("Source", selection: $source) {
                ForEach(Source.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)

            if let failure, isEmpty {
                DiscoverMessage(symbol: "wifi.exclamationmark", title: "Couldn't Load Music", detail: failure) {
                    Task { await load(force: true) }
                }
            } else if isEmpty && isLoading {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                    .listRowSeparator(.hidden)
            } else if isEmpty {
                Text(trimmedQuery.isEmpty ? "Nothing to show right now." : "No results for “\(trimmedQuery)”")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    switch source {
                    case .audius:
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                            RemoteTrackRow(track: track, queue: tracks, index: i, libraryIDs: libraryIDs)
                        }
                    case .archive:
                        ForEach(albums) { album in
                            NavigationLink { RemoteAlbumView(album: album) } label: {
                                RemoteAlbumRow(album: album)
                            }
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        Text(heading).font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
                        if isLoading { ProgressView() }
                    }
                } footer: {
                    Text(footnote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Discover")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: searchPrompt)
        .autocorrectionDisabled()
        .task(id: source.rawValue + "\n" + trimmedQuery) { await load() }
        .refreshable {
            // Its own task: SwiftUI cancels a refresh action when the list redraws under it.
            await Task { await load(force: true) }.value
        }
    }

    private var searchPrompt: String {
        source == .audius ? "Songs and Artists" : "Artists, Albums, Concerts"
    }

    private var heading: String {
        let shown = source == .audius ? tracksQuery : albumsQuery
        if let shown, !shown.isEmpty { return "Results" }
        return source == .audius ? "Trending on Audius" : "Popular Free Releases"
    }

    private var footnote: String {
        switch source {
        case .audius:
            return "Music from Audius, where artists share their own songs. The download button shows on songs the artist lets you keep."
        case .archive:
            return "Free netlabel releases and live concerts from the Internet Archive. Some concerts can be played but not saved."
        }
    }

    private func load(force: Bool = false) async {
        let q = trimmedQuery
        let wanted = source
        let shown = wanted == .audius ? tracksQuery : albumsQuery
        if !force, shown == q {
            isLoading = false
            failure = nil
            return
        }

        isLoading = true
        failure = nil
        if !force, !q.isEmpty {
            try? await Task.sleep(nanoseconds: 450_000_000) // wait for a pause in typing
        }
        if Task.isCancelled { return }

        do {
            switch wanted {
            case .audius:
                let found: [RemoteTrack]
                if q.isEmpty { found = try await Audius.trending() } else { found = try await Audius.search(q) }
                if Task.isCancelled || q != trimmedQuery || wanted != source { return } // answer to an old question
                tracks = found
                tracksQuery = q
            case .archive:
                let found = try await InternetArchive.search(q)
                if Task.isCancelled || q != trimmedQuery || wanted != source { return }
                albums = found
                albumsQuery = q
            }
        } catch {
            // Typing went on; the next search is already running.
            if Task.isCancelled || q != trimmedQuery || wanted != source { return }
            switch wanted {
            case .audius:
                tracks = []
                tracksQuery = nil
            case .archive:
                albums = []
                albumsQuery = nil
            }
            failure = Self.explain(error)
        }
        isLoading = false
    }

    static func explain(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "Your iPhone isn't connected to the internet."
            case .timedOut:
                return "The music service took too long to answer."
            default:
                break
            }
        }
        return error.localizedDescription
    }
}

/// Centered icon, title, explanation and a Try Again button, as a list row.
private struct DiscoverMessage: View {
    let symbol: String
    let title: String
    let detail: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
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
        .listRowSeparator(.hidden)
    }
}

// MARK: - Rows

/// A cover from the web, with the same shape and placeholder as library artwork.
struct RemoteCover: View {
    let url: URL?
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
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = ArtworkLoader.shared.cached(at: url) { image = hit; return }
            image = nil
            image = await ArtworkLoader.shared.image(at: url)
        }
    }
}

/// One song on the web: tap to play, with a save button where the source allows it.
struct RemoteTrackRow: View {
    enum Style { case artwork, track(Int) }

    let track: RemoteTrack
    let queue: [RemoteTrack]
    let index: Int
    var style: Style = .artwork
    let libraryIDs: Set<String>

    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var downloads: DiscoverDownloads
    @Environment(\.openURL) private var openURL

    private var isCurrent: Bool {
        guard let playing = player.current?.id else { return false }
        return playing == "remote:" + track.id || playing == DiscoverDownloads.relativePath(for: track)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.play(downloads.songs(for: queue, in: library), startAt: index)
            } label: {
                HStack(spacing: 12) {
                    leading
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 16))
                            .foregroundStyle(isCurrent ? Theme.accent : .primary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            saveControl
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button { player.playNext(downloads.songs(for: [track], in: library)) } label: {
                Label("Play Next", systemImage: "text.insert")
            }
            Button { player.addToQueue(downloads.songs(for: [track], in: library)) } label: {
                Label("Play Last", systemImage: "text.append")
            }
            if let page = track.pageURL {
                Button { openURL(page) } label: {
                    Label("Open on \(track.source)", systemImage: "safari")
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button { player.playNext(downloads.songs(for: [track], in: library)) } label: {
                Label("Play Next", systemImage: "text.insert")
            }
            .tint(.indigo)
        }
    }

    private var subtitle: String {
        switch style {
        case .artwork:
            return track.artist
        case .track:
            return track.duration > 0 ? formatTime(track.duration) : track.artist
        }
    }

    @ViewBuilder private var leading: some View {
        switch style {
        case .artwork:
            RemoteCover(url: track.artworkURL, cornerRadius: 5)
                .frame(width: 48, height: 48)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.45))
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                            .foregroundStyle(.white)
                    }
                }
        case .track(let number):
            Group {
                if isCurrent {
                    Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                        .foregroundStyle(Theme.accent)
                } else {
                    Text("\(number)").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 15))
            .frame(width: 26)
        }
    }

    @ViewBuilder private var saveControl: some View {
        switch downloads.state(of: track, libraryIDs: libraryIDs) {
        case .saving:
            ProgressView()
                .frame(width: 34, height: 40)
        case .saved:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 40)
                .accessibilityLabel("Saved to Library")
        case .idle:
            if track.canSave { saveButton(symbol: "arrow.down.circle", label: "Save to Library") }
        case .failed:
            if track.canSave { saveButton(symbol: "arrow.clockwise.circle", label: "Try Saving Again") }
        }
    }

    private func saveButton(symbol: String, label: String) -> some View {
        Button {
            Task { await downloads.save(track, into: library) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct RemoteAlbumRow: View {
    let album: RemoteAlbum

    var body: some View {
        HStack(spacing: 14) {
            RemoteCover(url: album.artworkURL, cornerRadius: 5, placeholderSymbol: Theme.albumSymbol)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).lineLimit(1)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var detail: String {
        var parts = [album.artist]
        if let year = album.year { parts.append(String(year)) }
        if album.isStreamOnly { parts.append("Listen only") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - A release on the Internet Archive

struct RemoteAlbumView: View {
    let album: RemoteAlbum

    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var downloads: DiscoverDownloads
    @Environment(\.openURL) private var openURL

    @State private var tracks: [RemoteTrack] = []
    @State private var isLoading = true
    @State private var failure: String?
    @State private var confirmSaveAll = false

    var body: some View {
        let libraryIDs = Set(library.songs.map { $0.id })
        let unsaved = tracks.filter { track -> Bool in
            guard track.canSave else { return false }
            let state = downloads.state(of: track, libraryIDs: libraryIDs)
            return state == .idle || state == .failed
        }
        List {
            header(unsaved: unsaved)
                .listRowSeparator(.hidden)

            if isLoading {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)
                    .listRowSeparator(.hidden)
            } else if let failure, tracks.isEmpty {
                DiscoverMessage(symbol: "wifi.exclamationmark", title: "Couldn't Load Songs", detail: failure) {
                    Task { await load() }
                }
            } else if tracks.isEmpty {
                Text("This release has no songs that can be played here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 30)
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                        RemoteTrackRow(track: track, queue: tracks, index: i,
                                       style: .track(track.trackNumber ?? i + 1), libraryIDs: libraryIDs)
                    }
                } footer: {
                    footer
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: album.id) {
            if tracks.isEmpty { await load() } // not again each time the screen comes back
        }
        .confirmationDialog(saveAllTitle(unsaved), isPresented: $confirmSaveAll, titleVisibility: .visible) {
            Button("Save to Library") {
                Task { await downloads.saveAll(unsaved, into: library) }
            }
        }
    }

    private func header(unsaved: [RemoteTrack]) -> some View {
        VStack(spacing: 14) {
            RemoteCover(url: album.artworkURL, cornerRadius: 10, placeholderSymbol: Theme.albumSymbol)
                .frame(width: 200, height: 200)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)

            VStack(spacing: 3) {
                Text(album.title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(album.artist)
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.center)
                if let year = album.year {
                    Text(String(year))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            PlayShuffleButtons(songs: downloads.songs(for: tracks, in: library))

            if !unsaved.isEmpty {
                Button { confirmSaveAll = true } label: {
                    Label("Save All to Library", systemImage: "arrow.down.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Theme.buttonFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(songCountSummary(count: tracks.count, duration: tracks.reduce(0) { $0 + $1.duration }))
            if tracks.allSatisfy({ !$0.canSave }) {
                Text("The band lets you listen to this recording but not download it.")
            } else if let license = Self.licenseName(tracks.first?.license) {
                Text("Shared under \(license).")
            }
            if let page = album.pageURL {
                Button("Open on archive.org") { openURL(page) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.vertical, 8)
    }

    private func saveAllTitle(_ unsaved: [RemoteTrack]) -> String {
        let count = unsaved.count == 1 ? "1 song" : "\(unsaved.count) songs"
        let bytes = unsaved.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
        guard bytes > 0 else { return "Save \(count) to your iPhone?" }
        let megabytes = max(1, Int((Double(bytes) / 1_000_000).rounded()))
        return "Save \(count) (\(megabytes) MB) to your iPhone?"
    }

    private func load() async {
        isLoading = true
        failure = nil
        do {
            let found = try await InternetArchive.tracks(of: album)
            if Task.isCancelled { return }
            tracks = found
        } catch {
            if Task.isCancelled { return }
            failure = DiscoverView.explain(error)
        }
        isLoading = false
    }

    /// "http://creativecommons.org/licenses/by-nc-sa/3.0/" -> "Creative Commons BY-NC-SA 3.0"
    static func licenseName(_ address: String?) -> String? {
        guard let address, let marker = address.range(of: "creativecommons.org/") else { return nil }
        let parts = address[marker.upperBound...].split(separator: "/").map { String($0) }
        guard parts.count >= 2 else { return "Creative Commons" }
        if parts[0] == "publicdomain" { return "Public Domain" }
        let version = parts.count >= 3 ? " " + parts[2] : ""
        return "Creative Commons " + parts[1].uppercased() + version
    }
}
