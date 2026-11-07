# Tonebox

An offline iPhone music player with an Apple Music–style UI. It plays audio stored in
its own **Documents** folder, which you fill from a PC — the companion
[`IphoneImport`](../iphone-import) app pushes songs in over USB (`house_arrest` → AFC),
or you can drop files in from the Finder / Files app.

No Mac required to build: GitHub Actions compiles an **unsigned `.ipa`**, and
Sideloadly / AltStore sign it with your own Apple ID when you install it.

## How it's built

- **SwiftUI**, iOS 16+, no third-party dependencies.
- Project is generated from [`project.yml`](project.yml) by **XcodeGen** — there is no
  committed `.xcodeproj` (it's regenerated in CI and locally), so nothing to rot.

## Build → install

1. Push this repo to GitHub. The **Build iOS IPA** workflow runs on every push to `main`
   (or trigger it manually under the Actions tab).
2. Download the `Tonebox-ipa` artifact → unzip to get `Tonebox.ipa`.
3. Install on your iPhone from Windows:
   - **Sideloadly** (simplest): open it, plug in the phone, drag in `Tonebox.ipa`, sign in
     with your Apple ID, Start.
   - **AltStore / SideStore** (best for a free Apple ID): auto-refreshes the 7-day signature
     over WiFi so the app doesn't expire on you.
4. On the iPhone: **Settings → General → VPN & Device Management** → trust your developer
   profile.

### Free Apple ID limits (none of which this app hits)
- Signature expires every **7 days** (AltStore re-signs automatically).
- Max **3** sideloaded apps at once.
- No push / iCloud / app-group entitlements (not used here).

## Getting music onto it

- **From the PC:** `IphoneImport` → Music page → pick songs → it writes the audio plus a
  `library.json` manifest into Tonebox's Documents. Or the CLI directly:
  ```
  iphone-import music-apps                               # confirm com.rea.tonebox is listed
  iphone-import music-copy --app com.rea.tonebox song1.m4a song2.mp3 ...
  ```
- **From the phone:** Files app → *On My iPhone → Tonebox*, or AirDrop → "Save to Files" →
  Tonebox.

Then pull-to-refresh (or tap the refresh button) in the app.

### `library.json` format (optional — the app also reads embedded tags)
```json
{
  "version": 1,
  "songs": {
    "Adele/25/01 Hello.m4a": {
      "title": "Hello",
      "artist": "Adele",
      "album": "25",
      "albumArtist": "Adele",
      "track": 1,
      "duration": 295.0,
      "artwork": "Artwork/25.jpg"
    }
  }
}
```
Keys are paths **relative to the app's Documents folder**. Artwork paths are relative too.
If a song isn't in the manifest, Tonebox reads the file's embedded title/artist/album/cover.

## Rename it / change the bundle id

Edit [`project.yml`](project.yml) (`PRODUCT_BUNDLE_IDENTIFIER`) and
[`Tonebox/Info.plist`](Tonebox/Info.plist) (`CFBundleDisplayName`). Keep the bundle id in
sync with the `--app` value you pass to `music-copy`.

## Supported audio

AAC/`.m4a`, `.mp3`, ALAC, WAV, AIFF, CAF via `AVAudioPlayer`. FLAC may work depending on
iOS; a later version can switch to `AVPlayer`/`AVAudioEngine` for broader format and
gapless support.
