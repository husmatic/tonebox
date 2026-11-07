"""Makes the in-app Garifuna drum glyph (used where the app used to show a music note).

    python make_app_glyph.py   -> Tonebox/Assets.xcassets/GarifunaDrum.imageset/

Source: artwork/garifuna-drum-maracas.png. The ink becomes the alpha channel of a black image, and
the asset is marked as a template so SwiftUI tints it like an SF Symbol (foregroundStyle).
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
SRC = DESIGN / "artwork" / "garifuna-drum-maracas.png"
OUT = DESIGN.parent / "Tonebox" / "Assets.xcassets" / "GarifunaDrum.imageset"
SIZE = 600  # one large image; the app scales it down with .resizable()

BOLDEN = 3.0  # px (at artwork scale) added around every stroke so thin lines survive at icon sizes

ink = 1.0 - np.asarray(Image.open(SRC).convert("L"), dtype=float) / 255.0
ink = (nd.distance_transform_edt(ink < 0.5) <= BOLDEN).astype(float)
ink = nd.gaussian_filter(ink, 0.7)  # soften the stair-steps again
ys, xs = np.nonzero(ink > 0.02)
ink = ink[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
h, w = ink.shape
side = max(h, w)
square = np.zeros((side, side))
square[(side - h) // 2:(side - h) // 2 + h, (side - w) // 2:(side - w) // 2 + w] = ink

alpha = Image.fromarray((square * 255).astype(np.uint8)).resize((SIZE, SIZE), Image.LANCZOS)
glyph = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
glyph.putalpha(alpha)

OUT.mkdir(parents=True, exist_ok=True)
glyph.save(OUT / "GarifunaDrum.png")
(OUT / "Contents.json").write_text(json.dumps({
    "images": [{"filename": "GarifunaDrum.png", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1},
    "properties": {"template-rendering-intent": "template"},
}, indent=2) + "\n")
print("wrote", OUT / "GarifunaDrum.png")
