#!/usr/bin/env python3
"""Puts the Call of Duty Wiki pictures saved from images.html where the apps
read them (Cold War's camo swatches, mastery icons and gun renders;
Vanguard's mastery camos and Season Five guns).

The wiki's picture host turns scripts away, so the pictures are saved by
hand: open images.html in Chrome, wait for every picture, File > Save Page
As... > "Web Page, Complete". Then:

    /usr/bin/python3 MW4CamoTracker/Tools/games/wiki_images/place.py ~/Downloads/camo-track-wiki_files
    /usr/bin/python3 MW4CamoTracker/Tools/games/convert_classic.py bocw vanguard

(the converter uses whichever of these pictures are there), bump the changed
files' versions, publish each game, `git add` the new Images/ files, and run
Tools/images-worker/deploy.sh.
"""
import json
import sys
import urllib.parse
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
GUN_WIDTH = 900  # the wiki's renders are up to 1920 across


def main(folder):
    saved = {}
    for p in Path(folder).expanduser().rglob("*"):
        if p.is_file():
            # By name without its ending: Chrome saves what it was served (name.webp for name.png)
            saved[urllib.parse.unquote(p.stem).lower().replace(" ", "_").lstrip(".")] = p
    placed, missing = 0, []
    for entry in json.loads((HERE / "images.json").read_text()):
        source = saved.get(entry["file"].rsplit(".", 1)[0].lower().replace(" ", "_").lstrip("."))
        if not source:
            missing.append(entry["file"])
            continue
        # Whatever the browser was served (often WebP under a .png name), as PNG
        image = Image.open(source).convert("RGBA")
        if "/Guns/" in entry["to"] and image.width > GUN_WIDTH:
            image = image.resize((GUN_WIDTH, round(image.height * GUN_WIDTH / image.width)), Image.LANCZOS)
        dest = ROOT / entry["to"]
        dest.parent.mkdir(parents=True, exist_ok=True)
        image.save(dest, optimize=True)
        placed += 1
    print(f"placed {placed}")
    if missing:
        print(f"not in {folder} ({len(missing)}): " + ", ".join(missing))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__.strip())
    main(sys.argv[1])
