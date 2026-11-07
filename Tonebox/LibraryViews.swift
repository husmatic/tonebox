import SwiftUI

// MARK: - Library (all songs)

struct LibraryView: View {
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        Group {
            if library.songs.isEmpty {
                EmptyLibrary(isScanning: library.isScanning)
            } else {
                List {
                    ForEach(Array(library.songsByTitle.enumerated()), id: \.element.id) { _, song in
                        Button {
                            play(song)
                        } label: {
                            SongRow(song: song, showArtwork: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Library")
        .toolbar { RescanButton() }
        .refreshable { await library.scan() }
    }

    private func play(_ song: Song) {
        let list = library.songsByTitle
        if let i = list.firstIndex(of: song) { player.play(list, startAt: i) }
    }
}

// MARK: - Albums

struct AlbumsView: View {
    @EnvironmentObject var library: MusicLibrary
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(library.albums) { album in
                    NavigationLink {
                        AlbumDetailView(album: album)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Artwork(song: album.representative, cornerRadius: 8)
                            Text(album.title)
                                .font(.system(size: 14, weight: .medium))
                                .lineLimit(1)
                            Text(album.artist)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .navigationTitle("Albums")
        .toolbar { RescanButton() }
        .overlay { if library.songs.isEmpty { EmptyLibrary(isScanning: library.isScanning) } }
    }
}

struct AlbumDetailView: View {
    let album: Album
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Artwork(song: album.representative, cornerRadius: 10)
                        .frame(width: 220, height: 220)
                        .shadow(radius: 12, y: 6)
                    Text(album.title).font(.title3.bold()).multilineTextAlignment(.center)
                    Text(album.artist).font(.subheadline).foregroundStyle(Theme.accent)

                    HStack(spacing: 12) {
                        Button { player.play(album.songs, startAt: 0) } label: {
                            Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        Button { player.play(album.songs.shuffled(), startAt: 0) } label: {
                            Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent.opacity(0.18))
                    .foregroundStyle(Theme.accent)
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowSeparator(.hidden)
            }

            Section {
                ForEach(Array(album.songs.enumerated()), id: \.element.id) { i, song in
                    Button { player.play(album.songs, startAt: i) } label: {
                        SongRow(song: song, showArtwork: false, trackNumber: song.trackNumber ?? i + 1)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Artists

struct ArtistsView: View {
    @EnvironmentObject var library: MusicLibrary

    var body: some View {
        List(library.artists, id: \.self) { artist in
            NavigationLink(artist) { ArtistDetailView(artist: artist) }
        }
        .listStyle(.plain)
        .navigationTitle("Artists")
        .toolbar { RescanButton() }
        .overlay { if library.songs.isEmpty { EmptyLibrary(isScanning: library.isScanning) } }
    }
}

struct ArtistDetailView: View {
    let artist: String
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var player: AudioPlayer

    private var songs: [Song] { library.songs(forArtist: artist) }

    var body: some View {
        List {
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                Button { player.play(songs, startAt: i) } label: {
                    SongRow(song: song, showArtwork: true)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
        .navigationTitle(artist)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Search

struct SearchView: View {
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var player: AudioPlayer
    @State private var query = ""

    private var results: [Song] {
        guard !query.isEmpty else { return [] }
        return library.songs.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.artist.localizedCaseInsensitiveContains(query)
                || $0.album.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            ForEach(Array(results.enumerated()), id: \.element.id) { i, song in
                Button { player.play(results, startAt: i) } label: {
                    SongRow(song: song, showArtwork: true)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Songs, artists, albums")
    }
}

// MARK: - Shared pieces

struct SongRow: View {
    let song: Song
    var showArtwork = true
    var trackNumber: Int? = nil

    @EnvironmentObject var player: AudioPlayer

    private var isCurrent: Bool { player.current?.id == song.id }

    var body: some View {
        HStack(spacing: 12) {
            if showArtwork {
                Artwork(song: song, cornerRadius: 5)
                    .frame(width: 46, height: 46)
            } else if let trackNumber {
                Text("\(trackNumber)")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.system(size: 16))
                    .foregroundStyle(isCurrent ? Theme.accent : .primary)
                    .lineLimit(1)
                if showArtwork {
                    Text(song.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)

            if isCurrent && player.isPlaying {
                Image(systemName: "waveform")
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct RescanButton: View {
    @EnvironmentObject var library: MusicLibrary
    var body: some View {
        Button {
            Task { await library.scan() }
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .disabled(library.isScanning)
    }
}

struct EmptyLibrary: View {
    let isScanning: Bool
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: isScanning ? "arrow.triangle.2.circlepath" : "music.note.list")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text(isScanning ? "Scanning…" : "No music yet")
                .font(.title3.weight(.semibold))
            if !isScanning {
                Text("Push songs from the IphoneImport app on your PC, then pull to refresh.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
