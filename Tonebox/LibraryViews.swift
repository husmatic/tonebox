import SwiftUI

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        Group {
            if library.songs.isEmpty {
                EmptyLibrary(isScanning: library.isScanning || !library.hasScanned)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        let recent = library.recentlyAddedAlbums

                        if let hero = recent.first {
                            NavigationLink { AlbumDetailView(albumId: hero.id) } label: {
                                HeroCard(album: hero)
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 20)
                        }

                        PlayShuffleButtons(songs: library.songsByTitle)
                            .padding(.horizontal, 20)

                        if recent.count > 1 {
                            Shelf(title: "Recently Added") {
                                ForEach(recent.dropFirst().prefix(15)) { album in
                                    NavigationLink { AlbumDetailView(albumId: album.id) } label: {
                                        AlbumTile(album: album).frame(width: 160)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        let playlists = library.playlists
                        if !playlists.isEmpty {
                            Shelf(title: "Your Playlists") {
                                ForEach(playlists) { pl in
                                    NavigationLink { PlaylistDetailView(name: pl.name) } label: {
                                        PlaylistTile(playlist: pl).frame(width: 160)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        let artists = library.artists
                        if artists.count > 1 {
                            Shelf(title: "Artists") {
                                ForEach(artists.prefix(20), id: \.self) { artist in
                                    NavigationLink { ArtistDetailView(artist: artist) } label: {
                                        VStack(spacing: 8) {
                                            ArtistAvatar(song: library.songs(forArtist: artist).first)
                                                .frame(width: 110, height: 110)
                                            Text(artist)
                                                .font(.system(size: 13, weight: .medium))
                                                .lineLimit(1)
                                        }
                                        .frame(width: 110)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 12)
                }
                .refreshable { await library.scan() }
            }
        }
        .navigationTitle("Home")
        .toolbar { RescanButton() }
    }
}

private struct HeroCard: View {
    let album: Album
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        Artwork(song: album.representative, cornerRadius: 14)
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("RECENTLY ADDED")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                        Text(album.title)
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(album.artist)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { player.play(album.songs) } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(width: 44, height: 44)
                            .background(.white, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
                .background(
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                )
            }
            .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }
}

/// A titled, horizontally scrolling row.
struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title2.bold())
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { content }
                    .padding(.horizontal, 20)
            }
        }
    }
}

// MARK: - Library (Apple Music's Library tab: categories + Recently Added)

struct LibraryView: View {
    @EnvironmentObject var library: MusicLibrary
    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LibraryMenuRow(title: "Playlists", symbol: "music.note.list") { PlaylistsView() }
                LibraryMenuRow(title: "Artists", symbol: "music.mic") { ArtistsView() }
                LibraryMenuRow(title: "Albums", symbol: "square.stack") { AlbumsView() }
                LibraryMenuRow(title: "Songs", symbol: "music.note") {
                    SongListScreen(title: "Songs", songs: library.songsByTitle)
                }
                if !library.genres.isEmpty {
                    LibraryMenuRow(title: "Genres", symbol: "guitars") { GenresView() }
                }

                if library.songs.isEmpty {
                    EmptyLibrary(isScanning: library.isScanning || !library.hasScanned)
                        .padding(.top, 60)
                } else {
                    Text("Recently Added")
                        .font(.title2.bold())
                        .padding(.horizontal, 20)
                        .padding(.top, 28)
                        .padding(.bottom, 12)
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(library.recentlyAddedAlbums.prefix(30)) { album in
                            NavigationLink { AlbumDetailView(albumId: album.id) } label: {
                                AlbumTile(album: album)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            }
        }
        .navigationTitle("Library")
        .toolbar { RescanButton() }
        .refreshable { await library.scan() }
    }
}

private struct LibraryMenuRow<Destination: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: symbol)
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 28)
                    Text(title)
                        .font(.system(size: 20))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 11)
                Divider().padding(.leading, 42)
            }
            .padding(.leading, 20)
            .padding(.trailing, 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Playlists

struct PlaylistsView: View {
    @EnvironmentObject var library: MusicLibrary
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        List {
            Button { newName = ""; showNew = true } label: {
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.buttonFill)
                        .frame(width: 56, height: 56)
                        .overlay(Image(systemName: "plus").font(.title2).foregroundStyle(Theme.accent))
                    Text("New Playlist…").foregroundStyle(Theme.accent)
                }
            }
            .buttonStyle(.plain)

            ForEach(library.playlists) { pl in
                NavigationLink { PlaylistDetailView(name: pl.name) } label: {
                    HStack(spacing: 14) {
                        PlaylistArtwork(playlist: pl, cornerRadius: 6).frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pl.name).lineLimit(1)
                            Text(songCountSummary(count: pl.songs.count, duration: 0))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { library.deletePlaylist(pl.name) } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Playlists")
        .alert("New Playlist", isPresented: $showNew) {
            TextField("Playlist name", text: $newName)
            Button("Create") { library.addToPlaylist(newName, songs: []) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Add songs to it from any song’s ••• menu.")
        }
    }
}

struct PlaylistDetailView: View {
    let name: String
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let playlist = library.playlist(named: name) ?? Playlist(name: name, songs: [])
        List {
            Section {
                VStack(spacing: 10) {
                    PlaylistArtwork(playlist: playlist, cornerRadius: 10)
                        .frame(width: 240, height: 240)
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                    Text(playlist.name).font(.title2.bold()).multilineTextAlignment(.center)
                    PlayShuffleButtons(songs: playlist.songs).padding(.top, 6)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowSeparator(.hidden)
            }

            Section {
                ForEach(Array(playlist.songs.enumerated()), id: \.element.id) { i, song in
                    SongRow(song: song, queue: playlist.songs, index: i, playlistName: name)
                }
            } footer: {
                if !playlist.songs.isEmpty {
                    Text(songCountSummary(count: playlist.songs.count, duration: playlist.totalDuration))
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.top, 8)
                } else {
                    Text("This playlist is empty. Add songs from any song’s ••• menu, or from the PC importer.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button(role: .destructive) {
                    library.deletePlaylist(name)
                    dismiss()
                } label: { Label("Delete Playlist", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }
}

struct PlaylistTile: View {
    let playlist: Playlist
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PlaylistArtwork(playlist: playlist, cornerRadius: 8)
            Text(playlist.name)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
            Text(songCountSummary(count: playlist.songs.count, duration: 0))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: - Albums

struct AlbumsView: View {
    @EnvironmentObject var library: MusicLibrary
    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(library.albums) { album in
                    NavigationLink { AlbumDetailView(albumId: album.id) } label: {
                        AlbumTile(album: album)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .navigationTitle("Albums")
        .overlay { if library.songs.isEmpty { EmptyLibrary(isScanning: library.isScanning) } }
    }
}

struct AlbumTile: View {
    let album: Album
    @EnvironmentObject var ui: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Artwork(song: album.representative, cornerRadius: 8)
            Text(album.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(album.artist)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .contextMenu { SongMenuItems(songs: album.songs) }
    }
}

struct AlbumDetailView: View {
    let albumId: String
    @EnvironmentObject var library: MusicLibrary

    var body: some View {
        if let album = library.album(id: albumId) {
            List {
                Section {
                    VStack(spacing: 6) {
                        Artwork(song: album.representative, cornerRadius: 10)
                            .frame(width: 250, height: 250)
                            .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                            .padding(.bottom, 10)
                        Text(album.title)
                            .font(.title3.bold())
                            .multilineTextAlignment(.center)
                        NavigationLink { ArtistDetailView(artist: album.artist) } label: {
                            Text(album.artist).font(.title3).foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                        let caption = [album.genre?.uppercased(), album.year.map { String($0) }]
                            .compactMap { $0 }.joined(separator: " · ")
                        if !caption.isEmpty {
                            Text(caption)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        PlayShuffleButtons(songs: album.songs).padding(.top, 10)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowSeparator(.hidden)
                }

                Section {
                    ForEach(Array(album.songs.enumerated()), id: \.element.id) { i, song in
                        SongRow(song: song, queue: album.songs, index: i, style: .track(song.trackNumber ?? i + 1))
                    }
                } footer: {
                    Text(songCountSummary(count: album.songs.count, duration: album.totalDuration))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
            }
            .listStyle(.plain)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("This album is no longer in your library.")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Artists

struct ArtistsView: View {
    @EnvironmentObject var library: MusicLibrary

    var body: some View {
        List(library.artists, id: \.self) { artist in
            NavigationLink { ArtistDetailView(artist: artist) } label: {
                HStack(spacing: 14) {
                    ArtistAvatar(song: library.songs(forArtist: artist).first)
                        .frame(width: 48, height: 48)
                    Text(artist).lineLimit(1)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Artists")
        .overlay { if library.songs.isEmpty { EmptyLibrary(isScanning: library.isScanning) } }
    }
}

struct ArtistAvatar: View {
    let song: Song?
    var body: some View {
        Artwork(song: song, cornerRadius: 0, placeholderSymbol: "music.mic")
            .clipShape(Circle())
    }
}

struct ArtistDetailView: View {
    let artist: String
    @EnvironmentObject var library: MusicLibrary

    var body: some View {
        let albums = library.albums(forArtist: artist)
        let songs = library.songs(forArtist: artist)
        List {
            Section {
                PlayShuffleButtons(songs: songs)
                    .listRowSeparator(.hidden)
            }
            if !albums.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(albums) { album in
                                NavigationLink { AlbumDetailView(albumId: album.id) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Artwork(song: album.representative, cornerRadius: 8)
                                        Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                        Text(album.year.map { String($0) } ?? " ")
                                            .font(.system(size: 13)).foregroundStyle(.secondary)
                                    }
                                    .frame(width: 150)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 0))
                    .listRowSeparator(.hidden)
                } header: {
                    Text("Albums").font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
                }
            }
            Section {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                    SongRow(song: song, queue: songs, index: i)
                }
            } header: {
                Text("Songs").font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
            }
        }
        .listStyle(.plain)
        .navigationTitle(artist)
    }
}

// MARK: - Genres

struct GenresView: View {
    @EnvironmentObject var library: MusicLibrary
    var body: some View {
        List(library.genres, id: \.self) { genre in
            NavigationLink(genre) {
                SongListScreen(title: genre, songs: library.songs(forGenre: genre))
            }
        }
        .listStyle(.plain)
        .navigationTitle("Genres")
    }
}

// MARK: - Songs

/// A plain song list with Play / Shuffle on top (Songs, a genre…).
struct SongListScreen: View {
    let title: String
    let songs: [Song]

    var body: some View {
        List {
            Section {
                PlayShuffleButtons(songs: songs)
                    .listRowSeparator(.hidden)
            }
            Section {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                    SongRow(song: song, queue: songs, index: i)
                }
            } footer: {
                Text(songCountSummary(count: songs.count, duration: songs.reduce(0) { $0 + $1.duration }))
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
    }
}

// MARK: - Search

struct SearchView: View {
    @EnvironmentObject var library: MusicLibrary
    @State private var query = ""

    private func matches(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(query) }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        List {
            if q.isEmpty {
                if !library.genres.isEmpty {
                    Section {
                        ForEach(library.genres, id: \.self) { genre in
                            NavigationLink(genre) {
                                SongListScreen(title: genre, songs: library.songs(forGenre: genre))
                            }
                        }
                    } header: {
                        Text("Browse by Genre").font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
                    }
                }
            } else {
                let artists = library.artists.filter(matches)
                let albums = library.albums.filter { matches($0.title) || matches($0.artist) }
                let songs = library.songsByTitle.filter { matches($0.title) || matches($0.artist) || matches($0.album) }

                if artists.isEmpty && albums.isEmpty && songs.isEmpty {
                    Text("No results for “\(q)”")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                        .listRowSeparator(.hidden)
                }
                if !artists.isEmpty {
                    Section("Artists") {
                        ForEach(artists.prefix(5), id: \.self) { artist in
                            NavigationLink { ArtistDetailView(artist: artist) } label: {
                                HStack(spacing: 14) {
                                    ArtistAvatar(song: library.songs(forArtist: artist).first)
                                        .frame(width: 44, height: 44)
                                    Text(artist)
                                }
                            }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("Albums") {
                        ForEach(albums.prefix(8)) { album in
                            NavigationLink { AlbumDetailView(albumId: album.id) } label: {
                                HStack(spacing: 14) {
                                    Artwork(song: album.representative, cornerRadius: 5)
                                        .frame(width: 48, height: 48)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.title).lineLimit(1)
                                        Text("Album · \(album.artist)")
                                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }
                if !songs.isEmpty {
                    Section("Songs") {
                        ForEach(Array(songs.prefix(100).enumerated()), id: \.element.id) { i, song in
                            SongRow(song: song, queue: Array(songs.prefix(100)), index: i)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Search")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Artists, Songs, Albums")
        .autocorrectionDisabled()
    }
}

// MARK: - Shared pieces

/// Apple Music's grey "▶ Play" / "⤮ Shuffle" pair.
struct PlayShuffleButtons: View {
    let songs: [Song]
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        HStack(spacing: 14) {
            pill("Play", symbol: "play.fill") { player.play(songs) }
            pill("Shuffle", symbol: "shuffle") { player.play(songs, shuffled: true) }
        }
        .disabled(songs.isEmpty)
    }

    private func pill(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Theme.buttonFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct SongRow: View {
    enum Style { case artwork, track(Int) }

    let song: Song
    let queue: [Song]
    let index: Int
    var style: Style = .artwork
    var playlistName: String? = nil

    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: AppState

    private var isCurrent: Bool { player.current?.id == song.id }
    private var showsArtist: Bool {
        if case .artwork = style { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { player.play(queue, startAt: index) } label: {
                HStack(spacing: 12) {
                    switch style {
                    case .artwork:
                        Artwork(song: song, cornerRadius: 5)
                            .frame(width: 48, height: 48)
                            .overlay {
                                if isCurrent {
                                    RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.45))
                                    Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                        .foregroundStyle(.white)
                                }
                            }
                    case .track(let n):
                        Group {
                            if isCurrent {
                                Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                    .foregroundStyle(Theme.accent)
                            } else {
                                Text("\(n)").foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 15))
                        .frame(width: 26)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 16))
                            .foregroundStyle(isCurrent ? Theme.accent : .primary)
                            .lineLimit(1)
                        if showsArtist {
                            Text(song.artist)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                SongMenuItems(songs: [song], playlistName: playlistName)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
        .contextMenu { SongMenuItems(songs: [song], playlistName: playlistName) }
        .swipeActions(edge: .leading) {
            Button { player.playNext([song]) } label: {
                Label("Play Next", systemImage: "text.insert")
            }
            .tint(.indigo)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { ui.confirmDelete = SongBatch(songs: [song]) } label: {
                Label("Delete", systemImage: "trash")
            }
            Button { ui.addToPlaylist = SongBatch(songs: [song]) } label: {
                Label("Playlist", systemImage: "text.badge.plus")
            }
            .tint(.orange)
        }
    }
}

/// Play Next / Play Last / Add to Playlist / Delete — shared by context menus and ••• buttons.
struct SongMenuItems: View {
    let songs: [Song]
    var playlistName: String? = nil

    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var ui: AppState

    var body: some View {
        Button { player.playNext(songs) } label: { Label("Play Next", systemImage: "text.insert") }
        Button { player.addToQueue(songs) } label: { Label("Play Last", systemImage: "text.append") }
        Button { ui.addToPlaylist = SongBatch(songs: songs) } label: {
            Label("Add to a Playlist…", systemImage: "text.badge.plus")
        }
        if let playlistName {
            Button { library.removeFromPlaylist(playlistName, songIds: Set(songs.map { $0.id })) } label: {
                Label("Remove from Playlist", systemImage: "minus.circle")
            }
        }
        Divider()
        Button(role: .destructive) { ui.confirmDelete = SongBatch(songs: songs) } label: {
            Label("Delete from Library", systemImage: "trash")
        }
    }
}

struct AddToPlaylistSheet: View {
    let batch: SongBatch
    @EnvironmentObject var library: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Button { newName = ""; showNew = true } label: {
                    Label("New Playlist…", systemImage: "plus")
                        .foregroundStyle(Theme.accent)
                }
                ForEach(library.playlists) { pl in
                    Button {
                        library.addToPlaylist(pl.name, songs: batch.songs)
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            PlaylistArtwork(playlist: pl, cornerRadius: 5).frame(width: 48, height: 48)
                            Text(pl.name).foregroundStyle(.primary)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Add \(batch.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .alert("New Playlist", isPresented: $showNew) {
                TextField("Playlist name", text: $newName)
                Button("Create") {
                    library.addToPlaylist(newName, songs: batch.songs)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct RescanButton: View {
    @EnvironmentObject var library: MusicLibrary
    var body: some View {
        Button {
            Task { await library.scan() }
        } label: {
            if library.isScanning {
                ProgressView()
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .disabled(library.isScanning)
    }
}

struct EmptyLibrary: View {
    let isScanning: Bool
    var body: some View {
        VStack(spacing: 14) {
            if isScanning {
                ProgressView().controlSize(.large)
                Text("Loading your music…")
                    .font(.title3.weight(.semibold))
            } else {
                Image(systemName: "music.note.house")
                    .font(.system(size: 56))
                    .foregroundStyle(Theme.accent)
                Text("No Music Yet")
                    .font(.title2.bold())
                Text("Plug your iPhone into the PC, open IphoneImport → Music, and add songs. They appear here the next time you open Tonebox.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
                Text("You can also drop files into Files → On My iPhone → Tonebox.")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 40)
    }
}
