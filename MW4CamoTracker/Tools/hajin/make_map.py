#!/usr/bin/env python3
"""Crops a new official Tac Map picture to the app's map, for publishing over the air.

    /usr/bin/python3 Tools/hajin/make_map.py <official map picture> <name>

Takes the full square map (any size; 4096 px is the official one), cuts out
build_hajin.py's CROP so every pin still lands, and writes
Images/DMZ/map/<name>.jpg. Use a new name each time (hajin-season-2): phones
keep what they download. Needs Pillow.
"""
import os, re, sys
from PIL import Image

here = os.path.dirname(os.path.abspath(__file__))
if len(sys.argv) != 3: sys.exit(__doc__)
source, name = sys.argv[1:]
x, y, side = map(int, re.search(r"^CROP = \((\d+), (\d+), (\d+)\)", open(os.path.join(here, "build_hajin.py")).read(), re.M).groups())
Image.MAX_IMAGE_PIXELS = None
full = Image.open(source).convert("RGB")
if full.width != full.height: sys.exit(f"{full.width} x {full.height}: expected the full square map")
k = full.width / 4096
out = os.path.join(here, "..", "..", "..", "Images", "DMZ", "map", name + ".jpg")
if os.path.exists(out): sys.exit("That name is taken: phones that have it would never see the new picture")
os.makedirs(os.path.dirname(out), exist_ok=True)
full.crop(tuple(round(v * k) for v in (x, y, x + side, y + side))).resize((side, side), Image.LANCZOS).save(out, quality=82, optimize=True)
print(os.path.normpath(out), os.path.getsize(out) // 1024, "KB")
print(f'Now set MAP_IMAGE_URL = "https://camo-track.app/Images/DMZ/map/{name}.jpg" in build_hajin.py')
