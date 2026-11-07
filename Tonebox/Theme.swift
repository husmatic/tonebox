import SwiftUI

enum Theme {
    /// Erému palette yellow (#FFD700); with black and white it matches the app icon.
    static let yellow = Color(red: 1.0, green: 215.0 / 255.0, blue: 0.0)
    /// Accent for icons, buttons and highlights: deep gold (#A07800) in light mode so it reads on white
    /// (about 4:1 contrast; the bright yellow is 1.4:1), palette yellow (#FFD700) in dark mode.
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 215.0 / 255.0, blue: 0.0, alpha: 1)
            : UIColor(red: 160.0 / 255.0, green: 120.0 / 255.0, blue: 0.0, alpha: 1)
    })
    /// Grey fill behind the Play / Shuffle buttons.
    static let buttonFill = Color(uiColor: .tertiarySystemFill)
    /// Height reserved above the tab bar for the floating mini player.
    static let miniPlayerHeight: CGFloat = 64
    /// Name that `SymbolImage` draws as the Garifuna drum glyph (asset "GarifunaDrum") instead of an SF Symbol.
    /// Used everywhere the app would otherwise show a music note.
    static let drumSymbol = "garifuna.drum"
    /// Side-view singer in a Garifuna headwrap (asset "GarifunaSinger"), used for Artists.
    static let singerSymbol = "garifuna.singer"
    /// Three Garifuna drummers from the ensemble drawing (asset "GarifunaEnsemble"), used for Playlists.
    static let ensembleSymbol = "garifuna.ensemble"
    /// A CD sliding out of its case, "GARIFUNA COLLECTIVE" on the cover (asset "GarifunaAlbum"), used for Albums.
    static let albumSymbol = "garifuna.album"
    /// The app's own glyphs: SymbolImage name -> asset name.
    static let customSymbols = [drumSymbol: "GarifunaDrum", singerSymbol: "GarifunaSinger",
                                ensembleSymbol: "GarifunaEnsemble", albumSymbol: "GarifunaAlbum"]
}

/// An SF Symbol, or one of the app's own glyphs (`Theme.customSymbols`). Tints with foregroundStyle
/// like a symbol; `size` is the symbol's point size.
struct SymbolImage: View {
    let name: String
    var size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        if let asset = Theme.customSymbols[name] {
            Image(asset)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size * 1.35, height: size * 1.35) // detailed artwork: draw it a bit larger
        } else {
            Image(systemName: name)
                .font(.system(size: size, weight: weight))
        }
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    if total >= 3600 {
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
    return String(format: "%d:%02d", total / 60, total % 60)
}

/// "12 songs, 48 minutes"
func songCountSummary(count: Int, duration: Double) -> String {
    let songs = count == 1 ? "1 song" : "\(count) songs"
    guard duration > 0 else { return songs }
    let minutes = Int((duration / 60).rounded())
    if minutes >= 60 {
        let h = minutes / 60, m = minutes % 60
        return "\(songs), \(h) hour\(h == 1 ? "" : "s")" + (m > 0 ? " \(m) minute\(m == 1 ? "" : "s")" : "")
    }
    return "\(songs), \(minutes) minute\(minutes == 1 ? "" : "s")"
}

/// A list of songs the user acted on (for sheets / confirmation dialogs).
struct SongBatch: Identifiable {
    let id = UUID()
    let songs: [Song]
    var title: String {
        songs.count == 1 ? "“\(songs[0].title)”" : "\(songs.count) songs"
    }
}

/// App-wide UI state: what's presented on top of the tabs.
@MainActor
final class AppState: ObservableObject {
    @Published var showNowPlaying = false
    @Published var addToPlaylist: SongBatch?
    @Published var confirmDelete: SongBatch?
}
