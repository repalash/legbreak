#!/usr/bin/env python3
"""Draws the Legbreak icon: a cricket ball sliced by the app's yellow playhead. A leg break is the ball that turns;
the stitches double as film perforations.

    scripts/make-icon.py    # writes AppIcon.icon for both apps (layers for Icon Composer) and docs/logo.svg

Then, on a Mac with Xcode 26 or later, scripts/make-icon.sh makes the compiled and .png files from them."""
import json, os

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ANGLE, SLIDE = 26, 58            # the cut's tilt, and how far the halves slide along it
R, GAP = 322, 100                # the ball, and the room the playhead takes
STITCHES, PITCH = 4, 130
STITCH_W, STITCH_H, INSET = 90, 54, 98
LINE_W, LINE_H = 38, 456         # the playhead (half height)


def layer(body, defs=""):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            f'{f"<defs>{defs}</defs>" if defs else ""}'
            f'<g transform="translate(512 512) rotate({ANGLE})">{body}</g></svg>\n')


def half(side, fill):
    x = side * GAP / 2
    y = -side * SLIDE
    return f'<path d="M{x} {y - R}A{R} {R} 0 0 {1 if side > 0 else 0} {x} {y + R}Z" fill="{fill}"/>'


def stitches(side, fill):
    x = side * (GAP / 2 + INSET) - STITCH_W / 2
    return "".join(
        f'<rect x="{x}" y="{-side * SLIDE + (i - (STITCHES - 1) / 2) * PITCH - STITCH_H / 2}" width="{STITCH_W}" '
        f'height="{STITCH_H}" rx="21" fill="{fill}"/>' for i in range(STITCHES))


def playhead(fill):
    return f'<rect x="{-LINE_W / 2}" y="{-LINE_H}" width="{LINE_W}" height="{2 * LINE_H}" rx="{LINE_W / 2}" fill="{fill}"/>'


BALL = ('<radialGradient id="ball" gradientUnits="userSpaceOnUse" cx="-150" cy="-150" r="680">'
        '<stop offset="0" stop-color="#ff6a50"/><stop offset=".5" stop-color="#e4322a"/>'
        '<stop offset="1" stop-color="#a51414"/></radialGradient>')
CREAM = "#fff6e6"


ICONS = ("Resources/AppIcon.icon", "iOS/Legbreak/AppIcon.icon")   # the same icon for the Mac and iOS builds


def write(path, text):
    path = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)



def group(name, shadow, translucency=None, glass=True):
    return {
        "layers": [{"image-name": f"{name}.svg", "name": name, "glass": glass}],
        "shadow": {"kind": "neutral", "opacity": shadow},
        "translucency": {"enabled": translucency is not None, "value": translucency or 0.5},
        "specular": glass,
    }


document = json.dumps({
    "fill": {"linear-gradient": ["display-p3:0.19000,0.19000,0.22000,1.00000", "display-p3:0.04000,0.04000,0.05000,1.00000"]},
    "groups": [group("playhead", 0.6), group("stitches", 0.3, glass=False), group("ball", 0.5)],
    "supported-platforms": {"squares": "shared"},
}, indent=2) + "\n"
for icon in ICONS:
    write(f"{icon}/icon.json", document)
    write(f"{icon}/Assets/ball.svg", layer(half(-1, "url(#ball)") + half(1, "url(#ball)"), BALL))
    write(f"{icon}/Assets/stitches.svg", layer(stitches(-1, CREAM) + stitches(1, CREAM)))
    write(f"{icon}/Assets/playhead.svg", layer(playhead("#ffd60a")))

# The flat version, full bleed: older systems, the web, and print
defs = BALL + ('<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#303038"/>'
               '<stop offset="1" stop-color="#0a0a0d"/></linearGradient>')
art = half(-1, "url(#ball)") + half(1, "url(#ball)") + stitches(-1, CREAM) + stitches(1, CREAM) + playhead("#ffd60a")
write("docs/logo.svg", layer(art, defs).replace("</defs>", '</defs><rect width="1024" height="1024" fill="url(#bg)"/>'))
print("wrote", *ICONS, "docs/logo.svg")
