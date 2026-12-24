# Erému

(The project, folder and bundle id are still named `tonebox`; only the name shown on the phone changed.)

An iPhone music player with an Apple Music–style UI. It plays audio stored in
its own **Documents** folder, which you fill from a PC — the companion
[`IphoneImport`](../iphone-import) app pushes songs in over USB (`house_arrest` → AFC),
or you can drop files in from the Finder / Files app. The **Discover** tab is a signed-out
YouTube Music client: it browses YouTube Music's catalogue and streams any song, played through
the same player as your own music.

No Mac required to build: GitHub Actions compiles an **unsigned `.ipa`**, and
Sideloadly / AltStore sign it with your own Apple ID when you install it.

## How it's built

- **SwiftUI**, iOS 16+, no third-party dependencies.
- Project is generated from [`project.yml`](project.yml) by **XcodeGen** — there is no
  committed `.xcodeproj` (it's regenerated in CI and locally), so nothing to rot.

## Build → install

1. Push this repo to GitHub. The **Build iOS IPA** workflow runs on every push to `main`
   (or trigger it manually under the Actions tab).
2. Download the `Eremu-ipa` artifact → unzip to get `Eremu.ipa`.
3. Install on your iPhone from Windows:
   - **Sideloadly** (simplest): open it, plug in the phone, drag in `Eremu.ipa`, sign in
     with your Apple ID, Start.
   - **AltStore / SideStore** (best for a free Apple ID): auto-refreshes the 7-day signature
     over WiFi so the app doesn't expire on you.
4. On the iPhone: **Settings → General → VPN & Device Management** → trust your developer
   profile.

### Free Apple ID limits (none of which this app hits)
- Signature expires every **7 days** (AltStore re-signs automatically).
- Max **3** sideloaded apps at once.
- No push / iCloud / app-group entitlements (not used here).

## What's in the app

- **Home**: the newest album as a hero card, Play/Shuffle for everything, and shelves for Recently
  Added, Your Playlists and Artists.
- **Library**: Playlists, Artists, Albums, Songs and Genres, plus a Recently Added grid, the same layout
  as Apple Music.
- **Discover**: a signed-out **YouTube Music** client, with no account or key. Everything you see —
  search, the home feed, charts, moods & genres, new releases, artists, albums and playlists —
  comes from the same web API that music.youtube.com uses, called without signing in. Tap a song
  and the app finds its audio address itself and streams it through the same mini player, Now
  Playing and lock screen as your own songs. Nothing is hosted by Erému, and streamed songs aren't
  stored on the iPhone (the audio is MP4/AAC, which plays through `AVPlayer`). It depends on
  YouTube's own clients serving plain stream addresses; if they come up empty it falls back to a
  public **Piped** instance (the same video, resolved there) and then to **JioSaavn** (a different
  catalogue, so the song is matched by name — conservatively, so it fails rather than play the wrong
  track). All signed-out, no key, nothing hosted by Erému.
- **Search**: artists, albums and songs, or browse by genre.
- **Floating mini player** above the tab bar. Tap or swipe it up for **Now Playing**: an
  artwork-tinted background, a scrub bar, the system volume, AirPlay, shuffle, repeat (all/one) and
  **Playing Next**. In Playing Next you tap a song to jump to it, drag to reorder, and swipe to remove.
- Every song has a ••• menu, a long-press menu and swipe actions: Play Next, Play Last, Add to a
  Playlist, Delete from Library.
- Plays in the background and on the lock screen. It pauses on a phone call or when headphones are
  unplugged.
- **Refreshes when you open it**, so songs pushed from the PC just appear.

## Getting music onto it

- **From the PC:** plug the iPhone in and open `IphoneImport` → **Music**. It finds Erému by
  itself, even with the team suffix Sideloadly adds to the bundle id. Add songs or a folder, set an
  optional playlist name, then **Add to iPhone**. The **On this iPhone** list shows what's already in
  Erému, and **Remove from iPhone** deletes songs. From the CLI:
  ```
  iphone-import music-copy --playlist "Road trip" D:\Music\Album1 song.mp3   # push files/folders
  iphone-import music-list                                                    # what's on the phone
  iphone-import music-remove --artist "Adele" --album "25"                    # delete
  ```
- **From the phone:** Files app → *On My iPhone → Erému*, or AirDrop → "Save to Files" →
  Erému. Songs without a manifest entry are read from their embedded tags.
- **From the web:** browse and play anything in the **Discover** tab (see above). Discover streams
  from YouTube Music and doesn't keep songs on the phone, so there's nothing there to pull to the PC.

### `library.json` format
Written by the importer and edited by the app (deletes, playlists). Each side keeps fields it doesn't
know about. The C# model is `IphoneImport.Core/Music/LibraryManifest.cs`.
```json
{
  "version": 2,
  "songs": {
    "Adele/25/01 Hello.m4a": {
      "title": "Hello",
      "artist": "Adele",
      "album": "25",
      "albumArtist": "Adele",
      "track": 1,
      "disc": 1,
      "year": 2015,
      "genre": "Pop",
      "duration": 295.0,
      "artwork": "Artwork/Adele - 25.jpg",
      "added": "2026-11-07T14:04:54Z",
      "size": 11845632
    }
  },
  "playlists": [
    { "name": "Road trip", "songs": ["Adele/25/01 Hello.m4a"] }
  ]
}
```
Keys are paths **relative to the app's Documents folder**. Artwork paths are relative too.
`added` drives Recently Added. Songs saved from Discover also carry `source` ("Audius" or
"Internet Archive"), `sourceUrl` (the song's web page) and, when known, `license`.

## Rename it / change the bundle id

Edit [`project.yml`](project.yml) (`PRODUCT_BUNDLE_IDENTIFIER`) and
[`Tonebox/Info.plist`](Tonebox/Info.plist) (`CFBundleDisplayName`). Keep the bundle id in
sync with `AppLibrary.FindTonebox` in the importer (it matches `com.rea.tonebox*` or the name
Erému, or its earlier names Erému/Tonebox). Keeping the bundle id lets a renamed build install over the old one with its songs.

## Supported audio

AAC/`.m4a`, `.mp3`, ALAC, WAV, AIFF, CAF via `AVAudioPlayer`. FLAC may work depending on
iOS; a later version can switch to `AVPlayer`/`AVAudioEngine` for broader format and
gapless support. Songs streamed from Discover are MP3 and play through `AVPlayer`.
