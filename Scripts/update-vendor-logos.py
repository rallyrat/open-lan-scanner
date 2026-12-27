#!/usr/bin/env python3
"""Build Resources/VendorLogos/logos.json from brands.txt and the Simple Icons package.

    Scripts/update-vendor-logos.py            # download the pinned release from npm
    Scripts/update-vendor-logos.py --from DIR # use an unpacked package
    Scripts/update-vendor-logos.py --check    # validate the generated file only

Run it after editing brands.txt, or to move to a newer Simple Icons release (change VERSION and
SHA512). Icons that Simple Icons lists under a licence of their own are refused: review them first.
"""
import argparse, base64, hashlib, io, json, math, pathlib, re, sys, tarfile, urllib.request

VERSION = "16.42.0"
SHA512 = "GhPr3w9sJV0Wi8zf/AKqy3or4MD1JB5V1q3EppENndNs642JYj04eqGXTFDziFTGmcJUVNQ/ylszEjbjceFn5w=="
ROOT = pathlib.Path(__file__).resolve().parent.parent
FOLDER = ROOT / "Resources/VendorLogos"
OUTPUT = FOLDER / "logos.json"
# Keep in step with VendorBrandRegistry.key in Swift.
ENDINGS = set("inc incorporated ltd limited co corp corporation company llc gmbh ag sa bv nv ab oy plc srl pte pty".split())


def key(name):
    words = re.findall(r"[^\W_]+", name.lower().replace("'", ""))
    while len(words) > 1 and words[-1] in ENDINGS:
        words.pop()
    return " ".join(words)


def outline(path):
    """The same shape written only as absolute M, L, C, and Z, with its extent.

    The app draws these directly, which stays sharp at any size and needs no SVG parser there.
    """
    pos, out, xs, ys = 0, [], [], []
    letter = re.compile(r"[\s,]*([MmLlHhVvCcSsQqTtAaZz])")
    number = re.compile(r"[\s,]*([-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)")
    flag = re.compile(r"[\s,]*([01])")  # Arc flags may touch the next number: "a1 1 0 01.5.5".
    x = y = sx = sy = cx = cy = 0.0
    command = previous = ""

    def take(pattern=number):
        nonlocal pos
        m = pattern.match(path, pos)
        if not m:
            raise ValueError(f"bad path near {path[pos:pos + 20]!r}")
        pos = m.end()
        return float(m.group(1))

    def text(*values):
        return " ".join(f"{v:.4f}".rstrip("0").rstrip(".").replace("-0", "0") if abs(v) < 5e-5 else
                        f"{v:.4f}".rstrip("0").rstrip(".") for v in values)

    def line(px, py, name="L"):
        out.append(f"{name} {text(px, py)}")
        xs.append(px); ys.append(py)

    def cubic(p0, p1, p2, p3):
        out.append(f"C {text(*p1, *p2, *p3)}")
        for i in range(17):
            t = i / 16
            w = ((1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t ** 3)
            xs.append(sum(a * p[0] for a, p in zip(w, (p0, p1, p2, p3))))
            ys.append(sum(a * p[1] for a, p in zip(w, (p0, p1, p2, p3))))

    while True:
        m = letter.match(path, pos)
        if m:
            command, pos = m.group(1), m.end()
        elif not path[pos:].strip(" ,\n"):
            break
        elif command in "Mm":
            command = "L" if command == "M" else "l"
        up = command.upper()
        ox, oy = (x, y) if command.islower() else (0.0, 0.0)
        if up == "Z":
            out.append("Z")
            x, y = sx, sy
        elif up in "ML":
            x, y = ox + take(), oy + take()
            if up == "M":
                sx, sy = x, y
            line(x, y, up)
        elif up == "H":
            x = ox + take(); line(x, y)
        elif up == "V":
            y = oy + take(); line(x, y)
        elif up in "CSQT":
            start = (x, y)
            if up in "ST":
                smooth = previous in ("CS" if up == "S" else "QT")
                first = (2 * x - cx, 2 * y - cy) if smooth else start
            else:
                first = (ox + take(), oy + take())
            if up in "CS":
                second, end = (ox + take(), oy + take()), (ox + take(), oy + take())
                cubic(start, first, second, end)
                cx, cy = second
            else:
                end = (ox + take(), oy + take())
                cubic(start, tuple(a + (b - a) * 2 / 3 for a, b in zip(start, first)),
                      tuple(a + (b - a) * 2 / 3 for a, b in zip(end, first)), end)
                cx, cy = first
            x, y = end
        elif up == "A":
            rx, ry, phi = abs(take()), abs(take()), math.radians(take())
            large, sweep = take(flag), take(flag)
            ex, ey = ox + take(), oy + take()
            c, s = math.cos(phi), math.sin(phi)
            dx, dy = (x - ex) / 2, (y - ey) / 2
            px, py = c * dx + s * dy, -s * dx + c * dy
            if not rx or not ry:
                line(ex, ey)
            elif px or py:
                scale = max(1, math.sqrt((px / rx) ** 2 + (py / ry) ** 2))
                rx, ry = rx * scale, ry * scale
                d = (rx * py) ** 2 + (ry * px) ** 2
                f = math.sqrt(max(0, (rx * ry) ** 2 - d) / d) * (-1 if large == sweep else 1)
                ux, uy = f * rx * py / ry, -f * ry * px / rx
                mx, my = c * ux - s * uy + (x + ex) / 2, s * ux + c * uy + (y + ey) / 2
                a = math.atan2((py - uy) / ry, (px - ux) / rx)
                b = math.atan2((-py - uy) / ry, (-px - ux) / rx)
                if sweep and b < a: b += 2 * math.pi
                if not sweep and b > a: b -= 2 * math.pi
                # Quarter turns at most: a cubic follows those to within 0.03 % of the radius.
                steps = max(1, math.ceil(abs(b - a) / (math.pi / 2) - 1e-9))
                h = (b - a) / steps
                k = 4 / 3 * math.tan(h / 4)
                def on(u, v): return (mx + rx * u * c - ry * v * s, my + rx * u * s + ry * v * c)
                here = (x, y)
                for i in range(steps):
                    p, q = a + h * i, a + h * (i + 1)
                    end = (ex, ey) if i == steps - 1 else on(math.cos(q), math.sin(q))
                    cubic(here, on(math.cos(p) - k * math.sin(p), math.sin(p) + k * math.cos(p)),
                          on(math.cos(q) + k * math.sin(q), math.sin(q) - k * math.cos(q)), end)
                    here = end
            x, y = ex, ey
        previous = up
    return " ".join(out), [round(v, 3) for v in (min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys))]


def package(folder):
    if folder:
        base = pathlib.Path(folder)
        return lambda name: (base / name).read_bytes()
    url = f"https://registry.npmjs.org/simple-icons/-/simple-icons-{VERSION}.tgz"
    data = urllib.request.urlopen(url, timeout=60).read()
    if base64.b64encode(hashlib.sha512(data).digest()).decode() != SHA512:
        sys.exit("The download does not match the pinned checksum.")
    archive = tarfile.open(fileobj=io.BytesIO(data))
    return lambda name: archive.extractfile("package/" + name).read()


def build(read):
    icons = {i["slug"]: i for i in json.loads(read("data/simple-icons.json"))}
    registered = {}
    for line in (ROOT / "Resources/OUI/vendors.tsv").read_text().splitlines():
        if line and not line.startswith("#"):
            name, prefixes = line.split("\t")
            registered[key(name)] = registered.get(key(name), 0) + len(prefixes.split())
    owner, brands, problems = {}, [], []
    for line in (FOLDER / "brands.txt").read_text().splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        slug, title, *names = [part.strip() for part in line.split("|")]
        icon = icons.get(slug)
        if not icon:
            problems.append(f"{slug}: not in Simple Icons {VERSION}"); continue
        if "license" in icon:
            problems.append(f"{slug}: has its own licence, {icon['license']}")
        for name in names:
            expected = not name.startswith("~")
            name = name.lstrip("~")
            if expected and key(name) not in registered:
                problems.append(f"{slug}: “{name}” is not a registered name")
            if owner.setdefault(key(name), slug) != slug:
                problems.append(f"{slug}: “{name}” also belongs to {owner[key(name)]}")
        svg = read(f"icons/{slug}.svg").decode()
        path = re.search(r'<path d="([^"]+)"', svg).group(1)
        path, bounds = outline(path)
        brands.append({"id": slug, "name": title, "color": icon["hex"], "bounds": bounds, "path": path,
                       "registered": [n.lstrip("~") for n in names], "source": icon["source"],
                       **({"guidelines": icon["guidelines"]} if "guidelines" in icon else {})})
    if problems:
        sys.exit("\n".join(problems))
    prefixes = sum(registered.get(k, 0) for k in owner)
    print(f"{len(brands)} logos, {sum(len(b['registered']) for b in brands)} registered names and spellings, "
          f"{prefixes:,} of {sum(registered.values()):,} prefixes")
    return {"format": "ols-logos-2", "source": f"Simple Icons {VERSION}", "license": "CC0-1.0", "brands": brands}


def check():
    data = json.loads(OUTPUT.read_text())
    assert data["format"] == "ols-logos-2" and data["brands"]
    for brand in data["brands"]:
        assert re.fullmatch(r"[0-9A-F]{6}", brand["color"]), brand["id"]
        assert re.fullmatch(r"M [MLCZ0-9.\- ]+", brand["path"]), brand["id"]
        assert brand["bounds"][2] > 0 and brand["bounds"][3] > 0, brand["id"]
    listed = [l.split("|")[0].strip() for l in (FOLDER / "brands.txt").read_text().splitlines() if l.strip() and l[0] != "#"]
    assert listed == [b["id"] for b in data["brands"]], "brands.txt changed: run this script without --check"
    print(f"{len(listed)} logos are valid")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--from", dest="folder", metavar="DIR")
    parser.add_argument("--check", action="store_true")
    options = parser.parse_args()
    if not options.check:
        OUTPUT.write_text(json.dumps(build(package(options.folder)), ensure_ascii=False, separators=(",", ":"), indent=0) + "\n")
    check()
