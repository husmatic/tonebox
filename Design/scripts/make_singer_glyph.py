"""Artists-row glyph from the line drawing of a singer in a Garifuna headwrap.

Source: sources/source-singer-drawing.webp (black lines, white figure, transparent background).
Cropped to the head, headwrap, hand and mic, down to the shoulders. The glyph is two-tone through
alpha, so it still tints like an SF Symbol: the figure's shape at 32% and the lines, made bolder so
they survive at menu-row size, at 100%.

    python make_singer_glyph.py
        -> artwork/singer-icon.png (preview: lines and fill in black on white)
        -> Tonebox/Assets.xcassets/GarifunaSinger.imageset (template glyph for the app)
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
SRC = DESIGN / "sources" / "source-singer-drawing.webp"
ARTWORK = DESIGN / "artwork"
ASSET = DESIGN.parent / "Tonebox" / "Assets.xcassets" / "GarifunaSinger.imageset"

CROP = (15, 10, 1190, 760)   # x0, y0, x1, y1 in the 1254 px drawing: head, wrap, hand, mic, shoulders
FILL = 0.32                  # opacity of the figure's shape behind the lines
BOLDEN = 6.0                 # px added round each line (source lines are ~7 px wide)
SIZE = 600

im = Image.open(SRC).convert("RGBA")
flat = Image.new("RGB", im.size, (255, 255, 255))
flat.paste(im, mask=im.getchannel("A"))
x0, y0, x1, y1 = CROP
shape = np.asarray(im.getchannel("A"), dtype=float)[y0:y1, x0:x1] / 255.0
lines = 1.0 - np.asarray(flat.convert("L"), dtype=float)[y0:y1, x0:x1] / 255.0

shape = nd.binary_fill_holes(shape > 0.5).astype(float)
bold = (nd.distance_transform_edt(lines < 0.5) <= BOLDEN).astype(float)
bold = np.clip(nd.gaussian_filter(bold, 1.0), 0, 1)
alpha = np.maximum(shape * FILL, bold)

h, w = alpha.shape
side = max(h, w)
sq = np.zeros((side, side))
sq[(side - h) // 2:(side - h) // 2 + h, (side - w) // 2:(side - w) // 2 + w] = alpha
a = Image.fromarray((sq * 255).astype(np.uint8)).resize((SIZE, SIZE), Image.LANCZOS)

glyph = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
glyph.putalpha(a)
ASSET.mkdir(parents=True, exist_ok=True)
glyph.save(ASSET / "GarifunaSinger.png")
(ASSET / "Contents.json").write_text(json.dumps({
    "images": [{"filename": "GarifunaSinger.png", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1},
    "properties": {"template-rendering-intent": "template"},
}, indent=2) + "\n")

ARTWORK.mkdir(exist_ok=True)
preview = (255 - np.asarray(a, dtype=float)).clip(0, 255).astype(np.uint8)
Image.fromarray(preview).save(ARTWORK / "singer-icon.png")
print("wrote", ASSET / "GarifunaSinger.png", "and", ARTWORK / "singer-icon.png")
