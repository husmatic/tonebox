"""Makes icons from Design/icons the app icon, optionally with a separate dark-mode icon.

    python set_app_icon.py                                   -> lists the choices and the current icons
    python set_app_icon.py 02-sound-wave                     -> one icon for light and dark mode
    python set_app_icon.py 05-garifuna-drum-black-on-white --dark 05-garifuna-drum-yellow-on-black

A unique prefix of a name works too. The icons are copied into
Tonebox/Assets.xcassets/AppIcon.appiconset (flattened, no transparency, 1024x1024) and Contents.json
is rewritten to point at them. The dark icon is shown on iOS 18+ when the home screen is set to Dark;
older iOS versions use the normal one. Commit and push to build.
"""
import json
import sys
from pathlib import Path

from PIL import Image

DESIGN = Path(__file__).resolve().parent.parent
ICONS = DESIGN / "icons"
APPICON = DESIGN.parent / "Tonebox" / "Assets.xcassets" / "AppIcon.appiconset"


def resolve(want, choices):
    want = want.removesuffix(".png")
    matches = [c for c in choices if c == want] or [c for c in choices if c.startswith(want)]
    if len(matches) != 1:
        sys.exit(f"'{want}' matches {matches or 'nothing'}; run without arguments to list the icons.")
    return matches[0]


def install(name, filename):
    img = Image.open(ICONS / f"{name}.png").convert("RGBA")
    flat = Image.new("RGB", img.size, (255, 255, 255))
    flat.paste(img, mask=img.getchannel("A"))
    flat.resize((1024, 1024), Image.LANCZOS).save(APPICON / filename)


def main():
    choices = sorted(p.stem for p in ICONS.glob("*.png"))
    args = sys.argv[1:]
    dark = None
    if "--dark" in args:
        i = args.index("--dark")
        if i + 1 >= len(args):
            sys.exit("--dark needs an icon name")
        dark = resolve(args[i + 1], choices)
        del args[i:i + 2]

    if not args:
        print("Icons:", *("  " + c for c in choices), sep="\n")
        src = ICONS / "CURRENT.txt"
        print("Current:", src.read_text().strip() if src.exists() else "(none)")
        return

    light = resolve(args[0], choices)
    for old in APPICON.glob("AppIcon*.png"):
        old.unlink()
    install(light, "AppIcon.png")
    base = {"idiom": "universal", "platform": "ios", "size": "1024x1024"}
    images = [{"filename": "AppIcon.png", **base}]
    if dark:
        install(dark, "AppIcon-dark.png")
        images.append({"appearances": [{"appearance": "luminosity", "value": "dark"}],
                       "filename": "AppIcon-dark.png", **base})
    contents = {"images": images, "info": {"author": "xcode", "version": 1}}
    (APPICON / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")
    (ICONS / "CURRENT.txt").write_text(
        f"light: Design/icons/{light}.png\n" + (f"dark:  Design/icons/{dark}.png\n" if dark else ""))
    print(f"App icon set to {light}" + (f", dark mode {dark}" if dark else "") + ". Commit and push to build.")


if __name__ == "__main__":
    main()
