#!/usr/bin/env python3
"""Gives raw captures rounded corners and a soft shadow.
Usage: frame-screenshots.py IN_DIR OUT_DIR [SCALE CORNER]   (needs Pillow)
  Mac windows from the app's snapshot mode:  frame-screenshots.py shots docs/screenshots
  iPhone simulator screenshots:              frame-screenshots.py shots docs/screenshots/ios 3 55"""
import sys, os
from PIL import Image, ImageDraw, ImageFilter

src, dst = sys.argv[1:3]
SCALE = int(sys.argv[3]) if len(sys.argv) > 3 else 2          # captures are 2x (Mac) or 3x (iPhone)
RADIUS = int(sys.argv[4] if len(sys.argv) > 4 else 22) * SCALE  # window or screen corner, in points
PAD = 56 * SCALE // 2 * 2 if SCALE == 2 else 40 * SCALE         # room for the shadow
os.makedirs(dst, exist_ok=True)

for name in sorted(os.listdir(src)):
    if not name.endswith(".png"):
        continue
    win = Image.open(os.path.join(src, name)).convert("RGBA")
    w, h = win.size
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), RADIUS, fill=255)
    win.putalpha(mask)

    canvas = Image.new("RGBA", (w + PAD * 2, h + PAD * 2), (0, 0, 0, 0))
    for blur, alpha, dy in ((40 * SCALE, 90, 18 * SCALE), (6 * SCALE, 60, 2 * SCALE)):
        shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        ImageDraw.Draw(shadow).rounded_rectangle((PAD, PAD + dy, PAD + w, PAD + h + dy), RADIUS, fill=(0, 0, 0, alpha))
        canvas = Image.alpha_composite(canvas, shadow.filter(ImageFilter.GaussianBlur(blur / 2)))
    # A hairline border, like the window server draws
    border = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(border).rounded_rectangle((PAD - 1, PAD - 1, PAD + w, PAD + h), RADIUS + 1, outline=(0, 0, 0, 40), width=2)
    canvas = Image.alpha_composite(canvas, border)
    canvas.alpha_composite(win, (PAD, PAD))
    canvas.save(os.path.join(dst, name), optimize=True)
    print("framed", name, canvas.size)
