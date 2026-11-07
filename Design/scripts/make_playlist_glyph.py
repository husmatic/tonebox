"""Playlists-row glyph: the three drummers from the Garifuna ensemble line drawing.

Source: sources/source-ensemble-drawing.webp (black lines, white figures, transparent background).
The whole scene (seven people across) would be a thin strip at 20 pt, and the dancers overlap each
other, so the glyph uses the three drummers in the middle, which stand apart cleanly. Same treatment
as the Artists glyph: the figures' shape at 30% and bolder lines at 100%, so it tints like a symbol.

    python make_playlist_glyph.py
        -> artwork/ensemble-icon.png (preview)
        -> Tonebox/Assets.xcassets/GarifunaEnsemble.imageset (template glyph for the app)
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
SRC = DESIGN / "sources" / "source-ensemble-drawing.webp"
ARTWORK = DESIGN / "artwork"
ASSET = DESIGN.parent / "Tonebox" / "Assets.xcassets" / "GarifunaEnsemble.imageset"

CROP = (612, 150, 1258, 730)  # x0, y0, x1, y1: the three drummers in the 1914x822 drawing
FILL = 0.30
BOLDEN = 4.0                  # this drawing is busier than the singer, so lighter than its 6
SIZE = 600

im = Image.open(SRC).convert("RGBA")
flat = Image.new("RGB", im.size, (255, 255, 255))
flat.paste(im, mask=im.getchannel("A"))
figures = nd.binary_fill_holes(np.asarray(im.getchannel("A")) > 128)
labels, _ = nd.label(figures)

x0, y0, x1, y1 = CROP
lab = labels[y0:y1, x0:x1]
ids, counts = np.unique(lab[lab > 0], return_counts=True)
keep = ids[counts > 0.15 * counts.max()]          # the drummers; drops slivers of the dancers
shape = np.isin(lab, keep)
lines = 1.0 - np.asarray(flat.convert("L"), dtype=float)[y0:y1, x0:x1] / 255.0
lines *= nd.binary_dilation(shape, iterations=3)

bold = (nd.distance_transform_edt(lines < 0.5) <= BOLDEN).astype(float)
bold = np.clip(nd.gaussian_filter(bold, 1.0), 0, 1)
alpha = np.maximum(shape * FILL, bold)

ys, xs = np.nonzero(alpha > 0.02)
alpha = alpha[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
h, w = alpha.shape
side = max(h, w)
sq = np.zeros((side, side))
sq[(side - h) // 2:(side - h) // 2 + h, (side - w) // 2:(side - w) // 2 + w] = alpha
a = Image.fromarray((sq * 255).astype(np.uint8)).resize((SIZE, SIZE), Image.LANCZOS)

glyph = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
glyph.putalpha(a)
ASSET.mkdir(parents=True, exist_ok=True)
glyph.save(ASSET / "GarifunaEnsemble.png")
(ASSET / "Contents.json").write_text(json.dumps({
    "images": [{"filename": "GarifunaEnsemble.png", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1},
    "properties": {"template-rendering-intent": "template"},
}, indent=2) + "\n")

ARTWORK.mkdir(exist_ok=True)
preview = (255 - np.asarray(a, dtype=float)).clip(0, 255).astype(np.uint8)
Image.fromarray(preview).save(ARTWORK / "ensemble-icon.png")
print("wrote", ASSET / "GarifunaEnsemble.png", "and", ARTWORK / "ensemble-icon.png")
