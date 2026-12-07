"""Draws the Raynotes icon: a dark notepad with a yellow band, a row of
perforation dots and two ruled lines.

python3 tool/icon/icon.py   writes tool/icon/icon.svg and tool/icon/full.svg

icon.svg is the tile on a 1024 canvas (824 tile at 100, continuous corners,
drop shadow), for web icons, the favicon and legacy Android launchers.
full.svg fills a 108dp adaptive-icon canvas edge to edge, so launchers can
cut their own shape; its middle 72dp matches the tile.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
TILE_X, TILE = 100, 824


def squircle(x, y, size, n=5.0, steps=240):
    a = size / 2
    cx, cy = x + a, y + a
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        pts.append(
            f"{cx + a * math.copysign(abs(c) ** (2 / n), c):.1f},"
            f"{cy + a * math.copysign(abs(s) ** (2 / n), s):.1f}"
        )
    return "M" + " L".join(pts) + " Z"


def y(frac):
    """A height inside the tile, as a fraction of it, in canvas units."""
    return TILE_X + frac * TILE


BAND, DOTS, LINE1, LINE2 = y(0.25), y(0.30), y(0.50), y(0.75)

DEFS = """
  <linearGradient id="body" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#2A2A2A"/><stop offset="1" stop-color="#181818"/></linearGradient>
  <linearGradient id="band" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#F9DC72"/><stop offset="1" stop-color="#F4C52E"/></linearGradient>
  <pattern id="ruling" width="8" height="8" patternUnits="userSpaceOnUse">
    <rect width="8" height="1.5" fill="#FFFFFF" opacity="0.025"/></pattern>
  <filter id="soft"><feGaussianBlur stdDeviation="3"/></filter>
"""


def art(left, right, top, bottom):
    """The notepad, drawn across the given canvas extent."""
    w = right - left
    dots = "".join(
        f'<circle cx="{x:.0f}" cy="{DOTS:.0f}" r="6.5" fill="#A3A3A3"/>'
        for x in [left + 22 + 44 * i for i in range(int(w // 44) + 1)]
    )
    lines = "".join(
        f'<rect x="{left}" y="{ly - 3:.0f}" width="{w}" height="6" fill="#8C8C8C"/>'
        f'<rect x="{left}" y="{ly - 6:.0f}" width="{w}" height="12" fill="#9A9A9A" opacity="0.25" filter="url(#soft)"/>'
        for ly in (LINE1, LINE2)
    )
    return f"""
  <rect x="{left}" y="{top}" width="{w}" height="{bottom - top}" fill="url(#body)"/>
  <rect x="{left}" y="{top}" width="{w}" height="{bottom - top}" fill="url(#ruling)"/>
  {lines}
  {dots}
  <rect x="{left}" y="{top}" width="{w}" height="{BAND - top:.0f}" fill="url(#band)"/>
  <rect x="{left}" y="{BAND:.0f}" width="{w}" height="8" fill="#000" opacity="0.35" filter="url(#soft)"/>"""


def tile():
    path = squircle(TILE_X, TILE_X, TILE)
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs>{DEFS}
  <clipPath id="clip"><path d="{path}"/></clipPath>
  <filter id="drop" x="-20%" y="-20%" width="140%" height="150%">
    <feGaussianBlur in="SourceAlpha" stdDeviation="12"/><feOffset dy="12"/>
    <feComponentTransfer><feFuncA type="linear" slope="0.3"/></feComponentTransfer>
    <feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
</defs>
<g filter="url(#drop)"><path d="{path}" fill="#181818"/></g>
<g clip-path="url(#clip)">{art(0, 1024, 0, 1024)}</g>
</svg>"""


def full():
    # 108dp canvas whose middle 72dp is the tile: 824 * 108 / 72 = 1236.
    size = TILE * 108 / 72
    origin = TILE_X - (size - TILE) / 2
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="{origin} {origin} {size} {size}" width="1024" height="1024">
<defs>{DEFS}</defs>{art(origin, origin + size, origin, origin + size)}</svg>"""


if __name__ == "__main__":
    for name, body in [("icon.svg", tile()), ("full.svg", full())]:
        with open(os.path.join(HERE, name), "w") as f:
            f.write(body)
    print("wrote icon.svg and full.svg")
