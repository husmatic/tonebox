"""Redraws every artwork and icon, then the contact sheet (Design/icon-options.png).

    python build_all.py
"""
import runpy
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
DESIGN = HERE.parent
ICONS = DESIGN / "icons"

ORDER = ["make_icons.py", "make_head_icon.py", "make_fist_maraca.py", "make_garifuna_drum.py", "make_app_icons.py", "make_app_glyph.py", "make_singer_glyph.py", "make_playlist_glyph.py", "make_album_glyph.py", "make_tab_icons.py"]


def font(size, bold=False):
    for name in (("segoeuib.ttf" if bold else "segoeui.ttf"), "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def squircle(img, size):
    """Icon at `size` px with iOS-style rounded corners."""
    t = img.convert("RGB").resize((size, size), Image.LANCZOS)
    big = Image.new("L", (size * 4, size * 4), 0)
    ImageDraw.Draw(big).rounded_rectangle([0, 0, size * 4 - 1, size * 4 - 1], radius=int(size * 4 * 0.2237), fill=255)
    return t, big.resize((size, size), Image.LANCZOS)


def contact_sheet(out):
    files = sorted(ICONS.glob("*.png"))
    cols, cell_w, cell_h, big, small = 3, 420, 380, 240, 60
    rows = (len(files) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * cell_w + 40, rows * cell_h + 110), (232, 232, 237))
    d = ImageDraw.Draw(sheet)
    d.text((40, 30), "Erému app icon options", fill=(20, 20, 20), font=font(34, bold=True))
    d.text((40, 72), "Large = App Store size, small = home screen. Pick one with: python Design/scripts/set_app_icon.py <name>",
           fill=(90, 90, 90), font=font(17))
    for i, f in enumerate(files):
        x, y = 40 + (i % cols) * cell_w, 120 + (i // cols) * cell_h
        img = Image.open(f)
        t, m = squircle(img, big)
        sheet.paste(t, (x, y), m)
        t, m = squircle(img, small)
        sheet.paste(t, (x + big + 24, y + big - small), m)
        d.text((x, y + big + 14), f.stem, fill=(20, 20, 20), font=font(20, bold=True))
    sheet.save(out)
    print("wrote", out)


if __name__ == "__main__":
    for script in ORDER:
        runpy.run_path(str(HERE / script), run_name="__main__")
    contact_sheet(DESIGN / "icon-options.png")
