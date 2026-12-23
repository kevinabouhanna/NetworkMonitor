#!/usr/bin/env python3
"""The website's moving copy of the Connections map (#988), drawn as the app draws it.

    python3 -I Scripts/site-map.py <site>

Writes the still map in two sizes, `assets/map.svg` and `assets/map-phone.svg`, and the arcs
their dots travel into `assets/map.js`, between its MAPS markers. The outlines come from
Resources/Geo/world.bin, and every colour, width and time from MapArcs.swift and
AppPalette.swift, so run it again when either changes. A number it can't find stops it.
The countries and their amounts are made up.
"""
import json
import math
import pathlib
import re
import struct
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = ROOT / "Sources/NetworkMonitorCore"
HOME = "FR"
# Down and up, in MB.
SAMPLE = {
    "US": (2900, 310), "DE": (640, 88), "IE": (410, 36), "JP": (96, 9), "BR": (38, 6),
    "IN": (21, 14), "SG": (150, 22), "AU": (12, 2), "ZA": (5, 1.4), "CA": (74, 8), "SE": (52, 31),
}
# Each picture: its size in points, how far it's zoomed, and where its middle is, in the
# projection's units. Antarctica is below both.
SIZES = {"map": (1040, 500, 1.2, 0.12, 0.23), "map-phone": (360, 240, 1.3, 0.1, 0.3)}


def number(text, name):
    found = re.search(rf"\b{name}\b[^=\n]*= ([\d.]+)", text)
    if not found:
        sys.exit(f"site-map: MapArcs.swift has no {name} any more: update Scripts/site-map.py")
    return float(found[1])


def match(pattern, text, what):
    found = re.search(pattern, text)
    if not found:
        sys.exit(f"site-map: can't find {what}: update Scripts/site-map.py")
    return found[1]


ARCS = (CORE / "MapArcs.swift").read_text()
PALETTE = (CORE / "AppPalette.swift").read_text()
RISE, PER, UP, CLEAR, WIDEST, OPACITY, BEAT, DOT, SPACING, LAND = (number(ARCS, n) for n in (
    "rise", "risePerDistance", "upRise", "clearance", "widest", "opacity", "beat", "dot",
    "landSpacing", "landDot"))
DASH = match(r"dash: \[CGFloat\] = \[([\d., ]+)\]", ARCS, "the dashes")
REACHED = match(r"reached = AppPalette\.connections\.opacity\(([\d.]+)\)", ARCS, "the land's colour")
DOWN_COLOUR, UP_COLOUR = ("#" + match(rf"let {n} = dynamic\(light: 0x\w+, dark: 0x(\w+)", PALETTE, n).lower()
                          for n in ("connections", "connectionsUpload"))


def world():
    data = (ROOT / "Resources/Geo/world.bin").read_bytes()
    magic, version, _, count = struct.unpack_from("<4sHHI", data)
    if magic != b"NMWM" or version != 1:
        sys.exit("site-map: world.bin's format changed")
    max_x = 2 * math.sqrt(3) * math.pi / (3 * 1.340264)
    scale, place, places = 32767 / max_x, 12, []
    for _ in range(count):
        code = data[place:place + 2].decode().strip()
        x, y, rings = struct.unpack_from("<hhH", data, place + 2)
        place += 8
        outline = []
        for _ in range(rings):
            points, = struct.unpack_from("<I", data, place)
            flat = struct.unpack_from(f"<{points * 2}h", data, place + 4)
            place += 4 + points * 4
            outline.append([(flat[i] / scale, flat[i + 1] / scale) for i in range(0, len(flat), 2)])
        places.append((code, (x / scale, y / scale), outline))
    return max_x, places


def width(mb):
    return min(WIDEST, 1 + max(0, math.log10(mb) + 1) * 0.8)


def head(line):
    return max(5, line * 2.2)


def arc(start, end, is_up):
    dx, dy = end[0] - start[0], end[1] - start[1]
    length = max(math.hypot(dx, dy), .001)
    height = (RISE + length * PER) * (UP if is_up else 1)
    nx, ny = -dy / length, dx / length
    if ny > 0:
        nx, ny = -nx, -ny
    cx, cy = (start[0] + end[0]) / 2 + nx * height, (start[1] + end[1]) / 2 + ny * height
    ex, ey = end[0] - cx, end[1] - cy
    arrival = max(math.hypot(ex, ey), .001)
    short = min(CLEAR, arrival / 3)
    return start, (cx, cy), (end[0] - ex / arrival * short, end[1] - ey / arrival * short)


def along(curve, t):
    (ax, ay), (bx, by), (cx, cy) = curve
    u = 1 - t
    return u * u * ax + 2 * u * t * bx + t * t * cx, u * u * ay + 2 * u * t * by + t * t * cy


def shaft(curve, line):
    """The curve as far as its arrow's base: the part of its length the app keeps."""
    a, b, c = curve
    straight = math.dist(a, c)
    keep = max(.3, 1 - head(line) * .8 / straight) if straight > 1 else 1
    points = [along(curve, i / 400) for i in range(401)]
    lengths = [0.0]
    for p, q in zip(points, points[1:]):
        lengths.append(lengths[-1] + math.dist(p, q))
    t = next(i for i, d in enumerate(lengths) if d >= keep * lengths[-1] - 1e-9) / 400
    return a, (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t), along(curve, t)


def arrow(curve, line):
    _, control, end = curve
    far, size = max(math.dist(control, end), .001), head(line)
    dx, dy = (end[0] - control[0]) / far, (end[1] - control[1]) / far
    bx, by = end[0] - dx * size, end[1] - dy * size
    return end, (bx - dy * size / 2, by + dx * size / 2), (bx + dy * size / 2, by - dx * size / 2)


def text(*points):
    return " ".join(f"{x:.1f} {y:.1f}" for x, y in points)


def crossings(rings, y):
    """Where the outlines cross a line across the map, left to right."""
    found = []
    for ring in rings:
        for (x1, y1), (x2, y2) in zip(ring, ring[1:] + ring[:1]):
            if (y1 > y) != (y2 > y):
                found.append(x1 + (y - y1) * (x2 - x1) / (y2 - y1))
    return sorted(found)


def draw(size):
    across, down, zoom, mid_x, mid_y = size
    max_x, places = world()
    scale = across / (2 * max_x) * .96 * zoom

    def point(p):
        return across / 2 + (p[0] - mid_x) * scale, down / 2 - (p[1] - mid_y) * scale

    labels, quiet, reached = {}, [], []
    for code, label, rings in places:
        labels.setdefault(code, point(label))
        drawn = [[point(p) for p in ring] for ring in rings]
        if code not in SAMPLE and code != HOME:
            quiet += drawn
            continue
        for ring in drawn:
            xs, ys = zip(*ring)
            # A speck, or an island outside the picture, shows nothing.
            if (max(max(xs) - min(xs), max(ys) - min(ys)) < 1.2
                    or max(xs) < 0 or min(xs) > across or max(ys) < 0 or min(ys) > down):
                continue
            kept = [ring[0]]
            for p in ring[1:]:
                if math.dist(p, kept[-1]) >= .7:
                    kept.append(p)
            reached.append("M" + text(*kept) + "z")

    dots, half = [], LAND / 2
    y = half
    while y < down:
        edges, columns = crossings(quiet, y), set()
        for left, right in zip(edges[::2], edges[1::2]):
            column = max(0, math.ceil((left - half) / SPACING))
            while column * SPACING + half <= min(right, across):
                columns.add(column)
                column += 1
        last = None
        for column in sorted(columns):
            dots.append(f"M{column * SPACING + half:.1f} {y:.1f}h0" if last is None
                        else f"m{(column - last) * SPACING:g} 0h0")
            last = column
        y += SPACING

    home = labels[HOME]
    svg, moving = [], []
    # Thinnest first, so the thickest is on top.
    for code in sorted(SAMPLE, key=lambda c: sum(SAMPLE[c])):
        for is_up in (False, True):
            line, there = width(SAMPLE[code][is_up]), labels[code]
            curve = arc(home, there, True) if is_up else arc(there, home, False)
            ink = UP_COLOUR if is_up else DOWN_COLOUR
            a, b, c = shaft(curve, line)
            style = f'stroke-dasharray="{DASH}"' if is_up else 'stroke-linecap="round"'
            svg.append(f'<path d="M{text(a)}Q{text(b, c)}" fill="none" stroke="{ink}" stroke-width="{line:.2f}" {style}/>'
                       f'<path d="M{text(*arrow(curve, line))}z" fill="{ink}"/>')
            # Where its dot starts: MapArcs.progress.
            seed = 37 if is_up else 0
            for letter in code:
                seed = seed * 31 + ord(letter)
            moving.append([round(v, 1) for p in curve for v in p] + [round(max(DOT, line + 1), 1), seed % 100 / 100])
    ends = "".join(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="2"/>' for x, y in (labels[c] for c in SAMPLE))
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{across}" height="{down}" viewBox="0 0 {across} {down}">'
            f'<path d="{"".join(dots)}" stroke="#fff" stroke-opacity=".275" stroke-width="{LAND:g}" stroke-linecap="round"/>'
            f'<path d="{"".join(reached)}" fill="{DOWN_COLOUR}" fill-opacity="{REACHED}" stroke="#242222" stroke-width=".5"/>'
            f'<g opacity="{OPACITY:g}">{"".join(svg)}</g><g fill="#fff">{ends}</g>'
            f'<circle cx="{home[0]:.1f}" cy="{home[1]:.1f}" r="4" fill="none" stroke="#fff" stroke-opacity=".8" stroke-width="2"/>'
            '</svg>\n'), {"width": across, "height": down, "arcs": moving}


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    assets = pathlib.Path(sys.argv[1]) / "assets"
    script = assets / "map.js"
    code, maps = script.read_text(), {}
    for name, size in SIZES.items():
        svg, maps[name] = draw(size)
        (assets / f"{name}.svg").write_text(svg)
        print(f"assets/{name}.svg  {len(svg) // 1024} KB")
    data = "\n".join(f"  {json.dumps(name)}: {json.dumps(m, separators=(',', ':'))}," for name, m in maps.items())
    new = f"// MAPS: written by Scripts/site-map.py on main.\nconst BEAT = {BEAT:g}, MAPS = {{\n{data}\n}};\n// END MAPS"
    code, times = re.subn(r"// MAPS.*?// END MAPS", lambda _: new, code, flags=re.S)
    if times != 1:
        sys.exit("site-map: assets/map.js has no MAPS markers")
    script.write_text(code)


main()
