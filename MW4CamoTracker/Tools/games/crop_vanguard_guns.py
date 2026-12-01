#!/usr/bin/env python3
"""Vanguard's gun pictures were 4K screenshots of the Gunsmith with a small
gun in a dark frame. This crops each to its gun (the biggest patch of detail
in the frame: the embers drifting behind it are specks) at 2:1, 1024 wide.

    /usr/bin/python3 MW4CamoTracker/Tools/games/crop_vanguard_guns.py [out folder]

Without a folder it rewrites Images/Guns/Vanguard in place; pictures already
no wider than 2000 are left alone, so it is safe to run again.
"""
import sys
from collections import deque
from pathlib import Path

from PIL import Image, ImageFilter

FOLDER = Path(__file__).resolve().parents[3] / "Images/Guns/Vanguard"
GRID = (96, 48)


def gun_box(im):
    """The gun's bounds as fractions of the frame."""
    edges = im.convert("L").resize((960, 480)).filter(ImageFilter.FIND_EDGES)
    cells = edges.resize(GRID, Image.BOX).load()  # mean edge strength per cell
    w, h = GRID
    on = {(x, y) for x in range(2, w - 2) for y in range(2, h - 2) if cells[x, y] > 9}
    best = set()
    while on:
        start = on.pop()
        patch, queue = {start}, deque([start])
        while queue:
            x, y = queue.popleft()
            for dx in (-2, -1, 0, 1, 2):
                for dy in (-2, -1, 0, 1, 2):
                    n = (x + dx, y + dy)
                    if n in on:
                        on.remove(n)
                        patch.add(n)
                        queue.append(n)
        if len(patch) > len(best):
            best = patch
    if not best:
        return None
    xs, ys = [p[0] for p in best], [p[1] for p in best]
    return min(xs) / w, min(ys) / h, (max(xs) + 1) / w, (max(ys) + 1) / h


def crop(path):
    im = Image.open(path).convert("RGB")
    if im.width <= 2000:
        return None
    box = gun_box(im)
    if not box:
        return None
    x0, y0, x1, y1 = box[0] * im.width, box[1] * im.height, box[2] * im.width, box[3] * im.height
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    width = max((x1 - x0) * 1.14, (y1 - y0) * 1.2 * 2)
    width = min(width, im.width, im.height * 2)
    height = width / 2
    left = min(max(0, cx - width / 2), im.width - width)
    top = min(max(0, cy - height / 2), im.height - height)
    return im.crop((round(left), round(top), round(left + width), round(top + height))).resize((1024, 512), Image.LANCZOS)


def main(out):
    done = 0
    for path in sorted(FOLDER.glob("*.png")):
        image = crop(path)
        if image:
            image.save((Path(out) if out else FOLDER) / path.name, optimize=True)
            done += 1
    print(f"cropped {done}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else None)
