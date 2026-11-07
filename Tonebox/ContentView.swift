import SwiftUI

struct ContentView: View {
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var player: AudioPlayer
    @State private var showNowPlaying = false

    var body: some View {
        TabView {
            NavigationStack { LibraryView() }
                .tabItem { Label("Library", systemImage: "music.note.house.fill") }

            NavigationStack { AlbumsView() }
                .tabItem { Label("Albums", systemImage: "square.stack.fill") }

            NavigationStack { ArtistsView() }
                .tabItem { Label("Artists", systemImage: "music.mic") }

            NavigationStack { SearchView() }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
        }
        .tint(Theme.accent)
        .safeAreaInset(edge: .bottom) {
            if player.current != nil {
                MiniPlayer()
                    .onTapGesture { showNowPlaying = true }
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
    }
}

// MARK: - Mini player (sits above the tab bar)

struct MiniPlayer: View {
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        HStack(spacing: 12) {
            Artwork(song: player.current, cornerRadius: 5)
                .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "")
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                Text(player.current?.artist ?? "")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)

            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 20))
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .overlay(Divider(), alignment: .top)
    }
}
