import SwiftUI

struct ContentView: View {
    @EnvironmentObject var library: MusicLibrary
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: AppState
    @EnvironmentObject var downloads: DiscoverDownloads

    var body: some View {
        TabView {
            NavigationStack { HomeView() }
                .miniPlayerSpace()
                .tabItem { Label("Home", image: "TabHome") }            // thatched-roof house

            NavigationStack { LibraryView() }
                .miniPlayerSpace()
                .tabItem { Label("Library", image: "TabLibrary") }      // stacked albums

            NavigationStack { DiscoverView() }
                .miniPlayerSpace()
                .tabItem { Label("Discover", systemImage: "globe") }    // free music from the web

            NavigationStack { SearchView() }
                .miniPlayerSpace()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
        }
        .overlay(alignment: .bottom) {
            if player.current != nil {
                MiniPlayer()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 49 + 6) // sit just above the tab bar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: player.current != nil)
        .fullScreenCover(isPresented: $ui.showNowPlaying) {
            NowPlayingView()
                .clearPresentationBackground() // dragging it down reveals the app underneath
        }
        .sheet(item: $ui.addToPlaylist) { batch in
            AddToPlaylistSheet(batch: batch)
        }
        .confirmationDialog(
            ui.confirmDelete.map { "Delete \($0.title) from your iPhone?" } ?? "",
            isPresented: Binding(
                get: { ui.confirmDelete != nil },
                set: { if !$0 { ui.confirmDelete = nil } }),
            titleVisibility: .visible,
            presenting: ui.confirmDelete
        ) { batch in
            Button("Delete from Library", role: .destructive) {
                player.forget(Set(batch.songs.map { $0.id }))
                library.delete(batch.songs)
            }
        } message: { _ in
            Text("The file is removed from Erému. Your copy on the PC isn't affected.")
        }
        .alert("Couldn't Save Song", isPresented: Binding(
            get: { downloads.lastError != nil },
            set: { if !$0 { downloads.lastError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(downloads.lastError ?? "")
        }
        .alert("Couldn't Play Song", isPresented: Binding(
            get: { player.streamError != nil },
            set: { if !$0 { player.streamError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.streamError ?? "")
        }
    }
}

// MARK: - Mini player (floats above the tab bar)

struct MiniPlayer: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: AppState

    var body: some View {
        HStack(spacing: 12) {
            Artwork(song: player.current, cornerRadius: 6)
                .frame(width: 44, height: 44)
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)

            Text(player.current?.title ?? "")
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)

            Spacer(minLength: 8)

            Button { player.toggle() } label: {
                ZStack {
                    if player.isBuffering {
                        ProgressView()      // a streamed song is still loading; tap to pause
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 21))
                    }
                }
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 19))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: 60)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottom) {
            // Thin progress line along the bottom edge.
            GeometryReader { geo in
                let frac = player.duration > 0 ? min(player.currentTime / player.duration, 1) : 0
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: geo.size.width * frac, height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 1)
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { ui.showNowPlaying = true }
        .gesture(
            DragGesture(minimumDistance: 20).onEnded { g in
                if g.translation.height < -30 { ui.showNowPlaying = true }
                else if g.translation.width < -50 { player.next() }
                else if g.translation.width > 50 { player.previous() }
            }
        )
    }
}

extension View {
    /// A transparent full-screen cover container (iOS 16.4+), so the view's own background is all you see.
    @ViewBuilder func clearPresentationBackground() -> some View {
        if #available(iOS 16.4, *) { presentationBackground(.clear) } else { self }
    }

    /// Keeps the last rows of every screen scrollable above the floating mini player.
    func miniPlayerSpace() -> some View { modifier(MiniPlayerSpace()) }
}

private struct MiniPlayerSpace: ViewModifier {
    @EnvironmentObject var player: AudioPlayer
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: player.current != nil ? Theme.miniPlayerHeight + 6 : 0)
        }
    }
}
