"""Erzeugt das App-Icon (1024 px PNG) im RigLab-CI: [ ● ] mit Mint-LED auf Tiefschwarz.

Aufruf: python3 scripts/make_icon.py Resources/AppIcon-1024.png
"""
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 1024
BLACK = (10, 10, 10, 255)
LINE = (42, 42, 42, 255)
WHITE = (255, 255, 255, 255)
SUBTLE = (126, 126, 126, 255)
MINT = (0, 247, 149, 255)

FONT_CANDIDATES = [
    "/System/Library/Fonts/HelveticaNeue.ttc",
    "/usr/share/fonts/opentype/inter/Inter-Regular.otf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
]


def font(size):
    for f in FONT_CANDIDATES:
        try:
            return ImageFont.truetype(f, size)
        except OSError:
            continue
    return ImageFont.load_default()


def main(out):
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # macOS-Icon-Raster: 824 px Fläche, 100 px Rand
    m, r = 100, 186
    base = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(base)
    d.rounded_rectangle([m, m, S - m, S - m], radius=r, fill=BLACK, outline=LINE, width=4)

    # Rack-Linien oben/unten (1px-Linien-Ästhetik)
    for y in (m + 120, S - m - 120):
        d.line([(m + 120, y), (S - m - 120, y)], fill=(31, 31, 31, 255), width=3)

    # Klammern [ ]
    w = 30
    top, bot = 330, 694
    lx, rx, arm = 262, 762, 86
    d.rectangle([lx, top, lx + w, bot], fill=WHITE)
    d.rectangle([lx, top, lx + arm, top + w], fill=WHITE)
    d.rectangle([lx, bot - w, lx + arm, bot], fill=WHITE)
    d.rectangle([rx - w, top, rx, bot], fill=WHITE)
    d.rectangle([rx - arm, top, rx, top + w], fill=WHITE)
    d.rectangle([rx - arm, bot - w, rx, bot], fill=WHITE)

    # LED-Glow
    cx, cy, rad = S // 2, 492, 62
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([cx - rad * 2.2, cy - rad * 2.2, cx + rad * 2.2, cy + rad * 2.2], fill=(0, 247, 149, 120))
    glow = glow.filter(ImageFilter.GaussianBlur(48))
    base = Image.alpha_composite(base, glow)
    d = ImageDraw.Draw(base)
    d.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=MINT)
    d.ellipse([cx - rad * 0.45, cy - rad * 0.55, cx + rad * 0.15, cy - rad * 0.05], fill=(170, 255, 215, 255))

    # SYNC-Label
    f = font(46)
    text = "S Y N C"
    tw = d.textlength(text, font=f)
    d.text((cx - tw / 2, 600), text, font=f, fill=SUBTLE)

    # Maske, damit der Glow nicht über die Fläche hinausgeht
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([m, m, S - m, S - m], radius=r, fill=255)
    img.paste(base, (0, 0), mask)
    img.save(out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "AppIcon-1024.png")
