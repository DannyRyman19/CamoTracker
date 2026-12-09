#!/usr/bin/env python3
"""Frame an emulator screenshot (1080x2400) as a Play Store phone shot
(1080x1920): a caption over the dark gradient, the screen in a rounded frame
with a thin grey border, matching fastlane/metadata/android/*/images/phoneScreenshots.

    /usr/bin/python3 tools/frame_play_shot.py <screen.png> "<caption>" <out.png>

Capture with the headless emulator (`emulator -avd pixel8 -no-window`), the
System UI demo mode for a 9:41 status bar, and
`adb emu screenrecord screenshot <dir>` (adb screencap hangs on this Mac).
"""
import os
import sys
from PIL import Image, ImageDraw, ImageFont

W, H = 1080, 1920
FRAME = (177, 257, 903, 1863)      # outer edge of the phone frame
RADIUS = 62
BORDER = (60, 62, 68)
TOP, BOTTOM = (58, 29, 43), (17, 18, 20)
FONT = os.path.join(os.path.dirname(__file__), "..", "app", "src", "main", "res", "font", "hitmarker.ttf")


def frame(screen_path, caption, out_path):
    canvas = Image.new("RGB", (W, H), BOTTOM)
    draw = ImageDraw.Draw(canvas)
    # The gradient fades from the top into the flat dark by about y 420
    for y in range(420):
        t = y / 420
        draw.line([(0, y), (W, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)))

    font = ImageFont.truetype(FONT, 96)
    try:
        font.set_variation_by_axes([700])
    except Exception:
        pass
    size = 96
    while draw.textlength(caption, font=font) > 940 and size > 60:
        size -= 2
        font = ImageFont.truetype(FONT, size)
        try:
            font.set_variation_by_axes([700])
        except Exception:
            pass
    box = draw.textbbox((0, 0), caption, font=font, anchor="ls")
    draw.text(((W - (box[2] - box[0])) / 2 - box[0], 212), caption, font=font, fill="white", anchor="ls")

    x0, y0, x1, y1 = FRAME
    fw, fh = x1 - x0, y1 - y0
    screen = Image.open(screen_path).convert("RGB")
    screen = screen.resize((fw, round(screen.height * fw / screen.width)), Image.LANCZOS).crop((0, 0, fw, fh))
    mask = Image.new("L", (fw, fh), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, fw - 1, fh - 1), RADIUS, fill=255)
    canvas.paste(screen, (x0, y0), mask)
    draw.rounded_rectangle((x0, y0, x1 - 1, y1 - 1), RADIUS, outline=BORDER, width=3)
    canvas.save(out_path, optimize=True)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    frame(*sys.argv[1:])
