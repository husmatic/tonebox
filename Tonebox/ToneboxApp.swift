import SwiftUI

@main
struct ToneboxApp: App {
    @StateObject private var library = MusicLibrary()
    @StateObject private var player = AudioPlayer()
    @StateObject private var ui = AppState()
    @StateObject private var downloads = DiscoverDownloads()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(ui)
                .environmentObject(downloads)
                .tint(Theme.accent)
                .task { await library.scan() }
        }
        .onChange(of: scenePhase) { phase in
            // Songs pushed from the PC (or dropped in via Files) show up when you come back to the app.
            if phase == .active && library.hasScanned {
                Task { await library.scan() }
            }
        }
    }
}
