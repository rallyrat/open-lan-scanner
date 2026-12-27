"""Draws the vector sources for the app icon. Called by generate-app-icon.sh; change the artwork here.

Writes to the icon folder:
  AppIcon.svg                   128 px and larger
  AppIcon-64.svg, -32.svg, -16.svg   simplified artwork for small sizes
  MenuBarIcon.svg               one-colour template
  AppIcon.icon                  Icon Composer document
and the GitHub social preview to the given path.

The system SVG renderer has no blur and no conic gradient, so shadows are stacked strokes and the
sweep is a stack of solid wedges that share their leading edge.
"""
import json
import math
import shutil
import sys
from pathlib import Path

CENTRE = 512
SWEEP_ANGLE, DEVICE_ANGLE = 35, -42  # degrees, anticlockwise from three o'clock
MINT, AMBER = "#5FF0D5", "#FFBE3F"


def point(radius, angle):
    angle = math.radians(angle)
    return CENTRE + radius * math.cos(angle), CENTRE - radius * math.sin(angle)


def stops(items):
    return "".join(f'<stop offset="{o}" stop-color="{c}" stop-opacity="{a}"/>' for o, c, a in items)


def linear(name, items, x1=0, y1=0, x2=0, y2=1):
    return f'<linearGradient id="{name}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}">{stops(items)}</linearGradient>'


def radial(name, items, cx=0.5, cy=0.5, r=0.5):
    return f'<radialGradient id="{name}" cx="{cx}" cy="{cy}" r="{r}">{stops(items)}</radialGradient>'


def disc(x, y, radius, fill, opacity=1):
    return f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{radius}" fill="{fill}" fill-opacity="{opacity}"/>'


def ring(radius, width, stroke, opacity=1):
    return (f'<circle cx="{CENTRE}" cy="{CENTRE}" r="{radius}" fill="none" stroke="{stroke}" '
            f'stroke-width="{width}" stroke-opacity="{opacity}"/>')


def beam(radius, width, stroke, opacity=1):
    x, y = point(radius, SWEEP_ANGLE)
    return (f'<path d="M{CENTRE} {CENTRE}L{x:.1f} {y:.1f}" stroke="{stroke}" stroke-width="{width}" '
            f'stroke-opacity="{opacity}" stroke-linecap="round"/>')


def mix(a, b, amount):
    a, b = ([int(c[i:i + 2], 16) for i in (1, 3, 5)] for c in (a, b))
    return "#%02X%02X%02X" % tuple(round(x + (y - x) * amount) for x, y in zip(a, b))


def sweep(radius, span, base, peak, power, steps=96):
    x0, y0 = point(radius, SWEEP_ANGLE)
    out, last = "", None
    for step in range(steps, 0, -1):
        colour = mix(base, MINT, peak * (1 - (step - 0.5) / steps) ** power)
        if colour == last:
            continue
        last = colour
        x1, y1 = point(radius, SWEEP_ANGLE + span * step / steps)
        out += (f'<path d="M{CENTRE} {CENTRE}L{x0:.2f} {y0:.2f}A{radius} {radius} 0 0 0 '
                f'{x1:.2f} {y1:.2f}Z" fill="{colour}"/>')
    return out + beam(radius - 3, 6, mix(base, MINT, peak))


def ring_shadow(radius, width, colour, opacity, offset, layers=14, spread=30):
    strokes = "".join(ring(radius, width + spread * (1 - k / layers) * 2, colour, opacity / layers)
                      for k in range(layers))
    return f'<g transform="translate(0 {offset})">{strokes}</g>'


def svg(defs, body, width=1024, height=1024):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
            f'viewBox="0 0 {width} {height}"><defs>{defs}</defs>{body}</svg>\n')


RIM = linear("rim", [(0, "#D8FFF6", 0.5), (0.2, "#D8FFF6", 0.08), (0.8, "#000", 0.05), (1, "#000", 0.3)])


def plate(body, inset, size, corner, rim=True):
    """Clips the artwork to the icon plate. Returns (defs, body)."""
    defs = (f'<clipPath id="plate-shape"><rect x="{inset}" y="{inset}" width="{size}" height="{size}" '
            f'rx="{corner}"/></clipPath>')
    out = (f'<rect x="{inset}" y="{inset}" width="{size}" height="{size}" rx="{corner}" fill="url(#plate)"/>'
           f'<g clip-path="url(#plate-shape)">{body}</g>')
    if rim:
        out += (f'<rect x="{inset + 2.5}" y="{inset + 2.5}" width="{size - 5}" height="{size - 5}" '
                f'rx="{corner - 2.5}" fill="none" stroke="url(#rim)" stroke-width="5"/>')
    return defs, out


def master():
    defs = (
        linear("plate", [(0, "#239389", 1), (0.38, "#125D62", 1), (1, "#05141F", 1)]) + RIM
        + radial("top-light", [(0, "#6FF5DF", 0.24), (1, "#6FF5DF", 0)], 0.5, 0, 0.75)
        + linear("ring", [(0, "#D9FFF7", 1), (0.45, "#7CF2DC", 1), (1, "#2FBFA9", 1)], 0.2, 0, 0.8, 1)
        + linear("lip", [(0, "#FFFFFF", 0.9), (0.5, "#FFFFFF", 0), (1, "#00343A", 0.55)], 0.2, 0, 0.8, 1)
        + radial("vignette", [(0, "#021018", 0), (0.68, "#021018", 0), (1, "#021018", 0.55)])
        + linear("recess", [(0, "#000A10", 0.6), (0.35, "#000A10", 0)])
        + radial("glow", [(0, "#FFB93A", 0.7), (0.3, "#FFB93A", 0.28), (1, "#FFB93A", 0)])
        + radial("bead", [(0, "#FFD879", 1), (0.55, AMBER, 1), (1, "#F29E1C", 1)], 0.42, 0.3, 0.8)
    )
    x, y = point(184, DEVICE_ANGLE)
    c = CENTRE
    body = (
        '<rect x="100" y="100" width="824" height="824" fill="url(#top-light)"/>'
        + ring_shadow(298, 30, "#03202A", 0.5, 14)
        + disc(c, c, 298, "#0C3640") + sweep(294, 175, "#0C3640", 0.92, 1.5)
        + disc(c, c, 298, "url(#vignette)") + disc(c, c, 286, "url(#recess)")
        + ring(98, 8, "#8FF5E2", 0.2) + ring(194, 8, "#8FF5E2", 0.28)
        + beam(274, 20, "#8FF5E2", 0.28) + beam(276, 8, "#F2FFFC")
        + disc(x, y, 150, "url(#glow)")
        + ring(298, 30, "url(#ring)") + ring(311, 4, "url(#lip)") + ring(285, 4, "url(#lip)", 0.55)
        + disc(x, y + 7, 49, "#021018", 0.35) + disc(x, y, 48, "url(#bead)")
        + f'<ellipse cx="{x - 12:.1f}" cy="{y - 20:.1f}" rx="15" ry="7" fill="#fff" fill-opacity=".32" '
          f'transform="rotate(-28 {x - 12:.1f} {y - 20:.1f})"/>'
        + disc(c, c, 15, "#E9FFFA")
    )
    # Apple's plate: 824 units, inset 100. macOS puts a grey plate behind other shapes.
    clip, body = plate(body, 100, 824, 185.4)
    return defs + clip, body


# Ring radius, ring width, device radius, device position, sweep span. Aligned to the pixel grid,
# where one pixel is 16, 32 or 64 units.
SMALL = {64: (296, 36, 60, 640, 160), 32: (292, 58, 74, 640, 145), 16: (352, 70, 94, 664, 110)}


def small(size):
    radius, width, device, position, span = SMALL[size]
    defs = linear("plate", [(0, "#1F877F", 1), (1, "#08222F", 1)]) + RIM
    body = disc(CENTRE, CENTRE, radius, "#0A2F39") + sweep(radius, span, "#0A2F39", 1, 1.05)
    body += ring(radius, width, "#86F4E0")
    if size == 16:
        body += disc(position, position, device + 30, "#0A2F39")
    body += disc(position, position, device, "#FFC03D")
    clip, body = plate(body, *((64, 896, 200) if size == 16 else (96, 832, 187)), rim=size != 16)
    return defs + clip, body


def menu_bar():
    x0, y0 = point(296, SWEEP_ANGLE)
    x1, y1 = point(296, SWEEP_ANGLE + 90)
    x, y = point(196, DEVICE_ANGLE)
    return "", (ring(400, 92, "#000")
                + f'<path d="M512 512L{x0:.1f} {y0:.1f}A296 296 0 0 0 {x1:.1f} {y1:.1f}Z"/>'
                + disc(x, y, 100, "#000"))


def icon_composer(folder):
    """macOS adds the plate shape, highlights and shadows, so these layers are flat."""
    shutil.rmtree(folder, ignore_errors=True)
    (folder / "Assets").mkdir(parents=True)
    x, y = point(182, DEVICE_ANGLE)
    glow = radial("glow", [(0, "#FFBE45", 0.6), (0.35, "#FFBE45", 0.22), (1, "#FFBE45", 0)])
    layers = {
        "device": disc(x, y, 50, AMBER),
        "ring": ring(296, 32, "#86F4E0"),
        "beam": beam(282, 10, "#EFFFFB") + disc(CENTRE, CENTRE, 15, "#EFFFFB"),
        "glow": disc(x, y, 140, "url(#glow)"),
        "inner-rings": ring(98, 8, "#8FF5E2", 0.22) + ring(194, 8, "#8FF5E2", 0.3),
        "scope": disc(CENTRE, CENTRE, 296, "#0C3640") + sweep(296, 175, "#0C3640", 0.95, 1.3),
    }
    for name, body in layers.items():
        # The canvas is the plate itself here, so scale the 824-unit plate up to 1024.
        scaled = f'<g transform="translate(512 512) scale(1.2427) translate(-512 -512)">{body}</g>'
        (folder / "Assets" / f"{name}.svg").write_text(svg(glow if name == "glow" else "", scaled))

    def colour(value):
        return "srgb:" + ",".join(f"{int(value[i:i + 2], 16) / 255:.4f}" for i in (1, 3, 5)) + ",1.0000"

    def group(names, glass):
        return {
            "layers": [{"image-name": f"{n}.svg", "name": n, "glass": glass} for n in names],
            "shadow": {"kind": "neutral" if glass else "none", "opacity": 0.5 if glass else 0},
            "translucency": {"enabled": False, "value": 0.5},
            "specular": glass,
        }

    document = {
        "fill": {"linear-gradient": [colour("#239389"), colour("#05141F")]},
        "groups": [group(["device"], True), group(["ring"], True),
                   group(["beam", "glow", "inner-rings", "scope"], False)],
        "supported-platforms": {"squares": "shared"},
    }
    (folder / "icon.json").write_text(json.dumps(document, indent=2) + "\n")


def social_preview():
    defs, icon = master()
    defs += (linear("backdrop", [(0, "#0F3F45", 1), (1, "#06161F", 1)], 0, 0, 1, 1)
             + radial("backdrop-light", [(0, "#2BA79B", 0.38), (1, "#2BA79B", 0)]))
    rings = "".join(f'<circle cx="300" cy="320" r="{r}" fill="none" stroke="#8FF5E2" stroke-opacity="{o}" '
                    'stroke-width="2"/>' for r, o in ((250, 0.12), (360, 0.09), (480, 0.06), (610, 0.04)))
    text = "font-family=\"Helvetica Neue\""
    body = (
        '<rect width="1280" height="640" fill="url(#backdrop)"/>'
        '<circle cx="300" cy="320" r="430" fill="url(#backdrop-light)"/>' + rings
        + f'<g transform="translate(100 120) scale(.390625)">{icon}</g>'
        + f'<text x="530" y="312" {text} font-size="66" font-weight="600" fill="#F4FFFC">Open LAN Scanner</text>'
        + f'<text x="532" y="366" {text} font-size="31" fill="#B4CDCD">See what is on your local network</text>'
        + f'<text x="532" y="416" {text} font-size="25" fill="#7CF2DC">Native macOS app  ·  Open source</text>'
    )
    return svg(defs, body, 1280, 640)


if __name__ == "__main__":
    icons, preview = Path(sys.argv[1]), Path(sys.argv[2])
    (icons / "AppIcon.svg").write_text(svg(*master()))
    for size in SMALL:
        (icons / f"AppIcon-{size}.svg").write_text(svg(*small(size)))
    (icons / "MenuBarIcon.svg").write_text(svg(*menu_bar()))
    icon_composer(icons / "AppIcon.icon")
    preview.write_text(social_preview())
