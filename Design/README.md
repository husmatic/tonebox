# Erému design files

![Icon options](icon-options.png)

| Folder | What's in it |
| --- | --- |
| `icons/` | The app-icon options: 1024×1024 PNGs, square, no transparency, as iOS wants. `01` and `02` also have editable SVGs. |
| `artwork/` | The full black-and-white pieces (fist with maraca, Garifuna drum with maracas) the `04`/`05` icons are made from. |
| `sources/` | The reference images everything was traced or measured from. |
| `scripts/` | The scripts that draw everything. Edit a number in one (colour, size, angle) and rebuild. |

Palette: yellow `#FFD700`, white `#FFFFFF`, black `#000000`.

## Choose or change the app icon

```sh
python Design/scripts/set_app_icon.py                   # list the icons and show the current one
python Design/scripts/set_app_icon.py 02-sound-wave     # use that icon (a unique prefix also works)
```

This copies the icon into `Tonebox/Assets.xcassets/AppIcon.appiconset/AppIcon.png`. Commit and push to
`main`; GitHub builds a new IPA, and installing it with Sideloadly updates the icon on the phone.

To add your own icon, drop a 1024×1024 PNG into `icons/` and pick it the same way.

## Rebuild everything

```sh
python Design/scripts/build_all.py
```

Redraws every icon and artwork and refreshes `icon-options.png`. Needs Python with Pillow, NumPy and
SciPy.

| Script | Draws |
| --- | --- |
| `make_icons.py` | `01-heart-bars`, `02-sound-wave` |
| `make_head_icon.py` | `03-head-headphones` |
| `make_fist_maraca.py` | `artwork/fist-maraca.png` |
| `make_garifuna_drum.py` | `artwork/garifuna-drum-maracas.png` |
| `make_app_icons.py` | `04-*` and `05-*` from the artwork, in three colourways |
| `make_app_glyph.py` | The in-app drum glyph (`Tonebox/Assets.xcassets/GarifunaDrum.imageset`) shown wherever a music note used to be: placeholder covers for songs and albums, the Songs row, the empty-library screen |
| `make_singer_glyph.py` | The in-app Artists-row glyph (`GarifunaSinger.imageset`) from `sources/source-singer-drawing.webp`, cropped to the head, headwrap, hand and mic; preview in `artwork/singer-icon.png` |
| `make_playlist_glyph.py` | The in-app Playlists glyph (`GarifunaEnsemble.imageset`): the three drummers from `sources/source-ensemble-drawing.webp`; preview in `artwork/ensemble-icon.png` |
| `make_album_glyph.py` | The Albums glyph (`GarifunaAlbum.imageset`): a CD sliding out of its case with GARIFUNA / COLLECTIVE on the cover and the disc, drawn as geometry. Also writes `artwork/album-cd.svg`, a true vector (paths only, lettering outlined, no fonts or bitmaps) |
| `make_tab_icons.py` | Tab-bar icons at 25 pt (1x/2x/3x): `TabHome` (house with a thatched palm roof, no chimney) and `TabLibrary` (the album glyph stacked Apple-style); previews `artwork/tab-*.png` |
| `set_app_icon.py` | Sets the app icon (see above) |
