"""Unified halo-free 8-bit grayscale BMFont icon atlas generator for all 5 Garmin HRM WatchApps.

Preserves the SkyRing / Garmin AMOLED BMFont root-cause fix across every app while keeping
each app's `resources/fonts/icons24.{png,fnt}` atlas separate and lean in RAM:
  - Outputs 8-bit grayscale white-on-black (`mode="L"`, `0=transparent`..`255=opaque`)
    with `alphaChnl=1 redChnl=0 greenChnl=0 blueChnl=0` (matching Garmin's BMFont spec).
  - Uses integer 16x16 box downsampling (`.reduce(16)`) instead of `LANCZOS` + RGBA,
    preventing negative-lobe sinc ringing from inflating `1/255` alpha ripples into
    solid 100%-bright concentric halo outlines on FR965 AMOLED hardware.

Usage:
  python tools/gen_icons.py --app all
  python tools/gen_icons.py --app walk|4x4|biofeedback|mobility|cycling
"""
import argparse
import math
import os
import re
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent


def _arc_pts(x1, y1, rx, ry, phi_deg, fa, fs, x2, y2, steps=48):
    if abs(x1 - x2) < 1e-6 and abs(y1 - y2) < 1e-6:
        return []
    rx, ry = abs(rx), abs(ry)
    if rx < 1e-6 or ry < 1e-6:
        return [(x2, y2)]
    phi = math.radians(phi_deg)
    cp, sp = math.cos(phi), math.sin(phi)
    dx2, dy2 = (x1 - x2) / 2.0, (y1 - y2) / 2.0
    x1p = cp * dx2 + sp * dy2
    y1p = -sp * dx2 + cp * dy2
    lam = (x1p**2) / (rx**2) + (y1p**2) / (ry**2)
    if lam > 1.0:
        s = math.sqrt(lam)
        rx *= s
        ry *= s
    num = max(0.0, rx**2 * ry**2 - rx**2 * y1p**2 - ry**2 * x1p**2)
    den = rx**2 * y1p**2 + ry**2 * x1p**2
    sq = math.sqrt(num / den) if den > 1e-9 else 0.0
    if bool(fa) == bool(fs):
        sq = -sq
    cxp = sq * rx * y1p / ry
    cyp = -sq * ry * x1p / rx
    cx = cp * cxp - sp * cyp + (x1 + x2) / 2.0
    cy = sp * cxp + cp * cyp + (y1 + y2) / 2.0

    def vang(ux, uy, vx, vy):
        return math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)

    ux, uy = (x1p - cxp) / rx, (y1p - cyp) / ry
    vx, vy = (-x1p - cxp) / rx, (-y1p - cyp) / ry
    t1 = vang(1.0, 0.0, ux, uy)
    dt = vang(ux, uy, vx, vy)
    if not fs and dt > 0:
        dt -= 2 * math.pi
    elif fs and dt < 0:
        dt += 2 * math.pi
    pts = []
    for i in range(1, steps + 1):
        t = t1 + dt * (i / steps)
        xr, yr = rx * math.cos(t), ry * math.sin(t)
        pts.append((cp * xr - sp * yr + cx, sp * xr + cp * yr + cy))
    return pts


def _parse_path(d: str):
    tokens = re.findall(r"[A-Za-z]|[-+]?(?:\d*\.\d+|\d+)", d)
    idx = 0
    subpaths = []
    cur = []
    cx = cy = sx = sy = 0.0
    cmd = None
    while idx < len(tokens):
        if tokens[idx].isalpha():
            cmd = tokens[idx]
            idx += 1
            if cmd in ("Z", "z"):
                if cur:
                    cur.append((sx, sy))
                    subpaths.append((cur, True))
                    cur = []
                cx, cy = sx, sy
                continue
        if cmd == "M":
            x, y = float(tokens[idx]), float(tokens[idx + 1]); idx += 2
            if cur: subpaths.append((cur, False))
            cx, cy = sx, sy = x, y; cur = [(cx, cy)]; cmd = "L"
        elif cmd == "m":
            x, y = cx + float(tokens[idx]), cy + float(tokens[idx + 1]); idx += 2
            if cur: subpaths.append((cur, False))
            cx, cy = sx, sy = x, y; cur = [(cx, cy)]; cmd = "l"
        elif cmd == "L":
            cx, cy = float(tokens[idx]), float(tokens[idx + 1]); idx += 2; cur.append((cx, cy))
        elif cmd == "l":
            cx += float(tokens[idx]); cy += float(tokens[idx + 1]); idx += 2; cur.append((cx, cy))
        elif cmd == "H":
            cx = float(tokens[idx]); idx += 1; cur.append((cx, cy))
        elif cmd == "h":
            cx += float(tokens[idx]); idx += 1; cur.append((cx, cy))
        elif cmd == "V":
            cy = float(tokens[idx]); idx += 1; cur.append((cx, cy))
        elif cmd == "v":
            cy += float(tokens[idx]); idx += 1; cur.append((cx, cy))
        elif cmd in ("A", "a"):
            rx, ry = float(tokens[idx]), float(tokens[idx + 1])
            rot = float(tokens[idx + 2])
            fa, fs = int(float(tokens[idx + 3])), int(float(tokens[idx + 4]))
            nx, ny = float(tokens[idx + 5]), float(tokens[idx + 6]); idx += 7
            if cmd == "a": nx += cx; ny += cy
            cur.extend(_arc_pts(cx, cy, rx, ry, rot, fa, fs, nx, ny))
            cx, cy = nx, ny
        elif cmd in ("C", "c"):
            x1, y1 = float(tokens[idx]), float(tokens[idx + 1])
            x2, y2 = float(tokens[idx + 2]), float(tokens[idx + 3])
            nx, ny = float(tokens[idx + 4]), float(tokens[idx + 5]); idx += 6
            if cmd == "c": x1 += cx; y1 += cy; x2 += cx; y2 += cy; nx += cx; ny += cy
            for s in range(1, 25):
                t = s / 24.0; mt = 1.0 - t
                cur.append((mt**3 * cx + 3 * mt**2 * t * x1 + 3 * mt * t**2 * x2 + t**3 * nx,
                            mt**3 * cy + 3 * mt**2 * t * y1 + 3 * mt * t**2 * y2 + t**3 * ny))
            cx, cy = nx, ny
        elif cmd in ("S", "s"):
            x2, y2 = float(tokens[idx]), float(tokens[idx + 1])
            nx, ny = float(tokens[idx + 2]), float(tokens[idx + 3]); idx += 4
            if cmd == "s": x2 += cx; y2 += cy; nx += cx; ny += cy
            x1, y1 = cx, cy
            for s in range(1, 25):
                t = s / 24.0; mt = 1.0 - t
                cur.append((mt**3 * cx + 3 * mt**2 * t * x1 + 3 * mt * t**2 * x2 + t**3 * nx,
                            mt**3 * cy + 3 * mt**2 * t * y1 + 3 * mt * t**2 * y2 + t**3 * ny))
            cx, cy = nx, ny
        else:
            raise ValueError(f"Unsupported SVG path command: {cmd}")
    if cur:
        subpaths.append((cur, False))
    return subpaths


def svg_icon(body: str, px: int, default_sw: float) -> Image.Image:
    S = 16
    W_hi = px * S
    scale = W_hi / 24.0
    im = Image.new("L", (W_hi, W_hi), 0)
    dr = ImageDraw.Draw(im)

    def stroke_poly(pts_24, sw_24, fill_closed=False):
        pts = [(x * scale, y * scale) for x, y in pts_24]
        if fill_closed and len(pts) >= 3:
            dr.polygon(pts, fill=255)
        if sw_24 <= 0:
            return
        r = (sw_24 * scale) / 2.0
        w_int = max(1, int(round(sw_24 * scale)))
        for i in range(len(pts) - 1):
            dr.line([pts[i], pts[i + 1]], fill=255, width=w_int)
        for x, y in pts:
            dr.ellipse([x - r, y - r, x + r, y + r], fill=255)

    for tag in re.finditer(r"<(circle|rect|path)\b([^>]*)/?>", body):
        kind, attrs = tag.group(1), tag.group(2)
        kv = dict(re.findall(r'(\w[\w-]*)="([^"]+)"', attrs))
        sw = float(kv.get("stroke-width", default_sw))
        is_filled = kv.get("fill") == "#fff"
        if kind == "circle":
            cx_v, cy_v, r_v = float(kv["cx"]) * scale, float(kv["cy"]) * scale, float(kv["r"]) * scale
            if is_filled:
                dr.ellipse([cx_v - r_v, cy_v - r_v, cx_v + r_v, cy_v + r_v], fill=255)
            else:
                ro = r_v + (sw * scale) / 2.0
                ri = max(0.0, r_v - (sw * scale) / 2.0)
                dr.ellipse([cx_v - ro, cy_v - ro, cx_v + ro, cy_v + ro], fill=255)
                if ri > 0:
                    dr.ellipse([cx_v - ri, cy_v - ri, cx_v + ri, cy_v + ri], fill=0)
        elif kind == "rect":
            x_v, y_v = float(kv["x"]) * scale, float(kv["y"]) * scale
            w_v, h_v = float(kv["width"]) * scale, float(kv["height"]) * scale
            rx_v = float(kv.get("rx", 0)) * scale
            if is_filled:
                dr.rounded_rectangle([x_v, y_v, x_v + w_v, y_v + h_v], radius=rx_v, fill=255)
            else:
                dr.rounded_rectangle(
                    [x_v, y_v, x_v + w_v, y_v + h_v],
                    radius=rx_v,
                    outline=255,
                    width=int(round(sw * scale)),
                )
        elif kind == "path":
            for pts_24, _ in _parse_path(kv["d"]):
                stroke_poly(pts_24, 0.0 if (is_filled and kv.get("stroke") == "none") else sw, fill_closed=is_filled)

    return im.reduce(S)


def pack(glyphs, pad=2, maxw=256):
    x = y = rowh = 0
    placed = []
    for g in glyphs:
        w, h = g["img"].size
        if x + w + pad > maxw:
            x = 0; y += rowh + pad; rowh = 0
        placed.append((x, y)); x += w + pad; rowh = max(rowh, h)
    H = y + rowh
    Hp = 8
    while Hp < H:
        Hp *= 2
    return placed, maxw, Hp


def write_fnt(out_dir: Path, face: str, name: str, px: int, icons: dict, sw: float):
    glyphs = [dict(id=ord(ch), img=svg_icon(body, px, sw), xo=0, yo=0, adv=px) for ch, body in icons.items()]
    placed, W, H = pack(glyphs)
    atlas = Image.new("L", (W, H), 0)
    lines = [
        f'info face="{face}" size={px} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=1 aa=1 padding=0,0,0,0 spacing=1,1 outline=0',
        f'common lineHeight={px} base={px} scaleW={W} scaleH={H} pages=1 packed=0 alphaChnl=1 redChnl=0 greenChnl=0 blueChnl=0',
        f'page id=0 file="{name}.png"',
        f'chars count={len(glyphs)}',
    ]
    for g, (gx, gy) in zip(glyphs, placed):
        a = g["img"]
        atlas.paste(a, (gx, gy))
        lines.append(
            f"char id={g['id']} x={gx} y={gy} width={a.size[0]} height={a.size[1]} "
            f"xoffset={g['xo']} yoffset={g['yo']} xadvance={g['adv']} page=0 chnl=15"
        )
    os.makedirs(out_dir, exist_ok=True)
    atlas.save(out_dir / f"{name}.png")
    (out_dir / f"{name}.fnt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    xml = [
        "<fonts>",
        "    <!-- Text uses Garmin native vector fonts; only 8-bit grayscale icon glyphs are bundled. -->",
        f'    <font id="F_icons24" filename="{name}.fnt" antialias="true" />',
        "</fonts>",
    ]
    (out_dir / "fonts.xml").write_text("\n".join(xml) + "\n", encoding="utf-8")
    return W, H, len(glyphs)


# Shared canonical SVG icon strokes (24x24 viewBox) reused selectively per app atlas
GLYPH_CHEST_POD = (
    '<path d="M1.5 10.2h4.6M1.5 13.8h4.6M17.9 10.2h4.6M17.9 13.8h4.6" stroke-width="2.1"/>'
    '<rect x="6.0" y="6.8" width="12.0" height="10.4" rx="3.8" stroke-width="2.1"/>'
    '<path d="M8.7 12.2h1.7l1.1-2.3 1.4 4.4 1.1-2.1h1.3" stroke-width="1.8"/>'
)
GLYPH_HEART = '<path d="M12 20.0s-7.5-4.5-7.5-10.0A4.2 4.2 0 0 1 12 7.3a4.2 4.2 0 0 1 7.5 2.7c0 5.5-7.5 10.0-7.5 10.0z"/>'
GLYPH_RECONNECT = '<path d="M19.2 12a7.2 7.2 0 1 1-2.1-5.1M19.4 4.2v3.6h-3.6" stroke-width="2.2"/>'
GLYPH_CHECK = '<path d="M4.5 12.6l5.0 5.0 10.0-10.8" stroke-width="2.4"/>'
GLYPH_GPS_TARGET = (
    '<circle cx="12" cy="12" r="5.6" stroke-width="2.0"/>'
    '<path d="M12 2.2v3.2M12 18.6v3.2M2.2 12h3.2M18.6 12h3.2" stroke-width="2.1"/>'
    '<circle cx="12" cy="12" r="1.7" fill="#fff" stroke="none"/>'
)
GLYPH_ASCENT = '<path d="M12 20.0V4.5M6.2 10.2L12 4.5l5.8 5.7" stroke-width="2.3"/>'
GLYPH_DESCENT = '<path d="M12 4.0v15.5M6.2 13.8L12 19.5l5.8-5.7" stroke-width="2.3"/>'


APP_SPECS = {
    "walk": {
        "dir": "Garmin_HRM_Walk_Hike",
        "face": "WalkHikeIcons",
        "px": 26,
        "sw": 2.15,
        "icons": {
            "C": GLYPH_CHEST_POD,
            "W": '<path d="M9.0 2.2h6.0v3.5H9.0zM9.0 18.3h6.0v3.5H9.0z" stroke-width="1.9"/><circle cx="12" cy="12" r="6.3" stroke-width="2.1"/><circle cx="12" cy="12" r="1.8" fill="#fff" stroke="none"/>',
            "H": GLYPH_HEART,
            "R": GLYPH_RECONNECT,
            "S": '<path d="M7.5 3.5c-1.9 0-3 2.2-3 4.8 0 2.1 1 3.5 3 3.5s3-1.4 3-3.5c0-2.6-1.1-4.8-3-4.8zM5.5 15.2c0 1.5.9 2.3 2 2.3s2-.8 2-2.3M16.5 6.5c-1.9 0-3 2.2-3 4.8 0 2.1 1 3.5 3 3.5s3-1.4 3-3.5c0-2.6-1.1-4.8-3-4.8zM14.5 18.2c0 1.5.9 2.3 2 2.3s2-.8 2-2.3"/>',
            "D": '<path d="M12 20.5s-5.8-5.4-5.8-10.2a5.8 5.8 0 1 1 11.6 0c0 4.8-5.8 10.2-5.8 10.2z"/><circle cx="12" cy="10.2" r="2.1" fill="#fff" stroke="none"/>',
            "M": '<path d="M2.2 19.2L9.4 6.5l4.2 6.8 2.8-4.3 5.4 10.2z" stroke-width="2.1"/>',
            "U": GLYPH_ASCENT,
            "V": GLYPH_DESCENT,
            "N": '<circle cx="12" cy="12" r="8.8" stroke-width="2.0"/><path d="M15.6 8.4l-2.2 5.2-5.0 2.0 2.0-5.0z" stroke-width="1.8"/>',
            "G": GLYPH_GPS_TARGET,
            "a": '<path d="M3 19.5h18M12 2.8v6.8M8.8 6.0L12 2.8l3.2 3.2"/>',
            "z": '<path d="M3 19.5h18M12 2.8v6.8M8.8 6.4L12 9.6l3.2-3.2"/>',
            "o": '<path d="M6.8 19.5a5.2 5.2 0 0 1 10.4 0"/>',
        },
    },
    "4x4": {
        "dir": "Garmin_HRM_4x4",
        "face": "FourByFourIcons",
        "px": 26,
        "sw": 2.15,
        "icons": {
            "C": GLYPH_CHEST_POD,
            "S": '<circle cx="12" cy="12" r="3.0" fill="#fff" stroke="none"/><path d="M7.5 16.5a6.4 6.4 0 0 1 0-9.0M16.5 7.5a6.4 6.4 0 0 1 0 9.0M4.5 19.5a10.6 10.6 0 0 1 0-15.0M19.5 4.5a10.6 10.6 0 0 1 0 15.0" stroke-width="2.0"/>',
            "M": '<path d="M2.5 19.0L10.0 6.5L14.8 14.0L17.5 10.5L21.5 19.0Z" stroke-width="2.1"/>',
            "H": GLYPH_HEART,
            "K": GLYPH_CHECK,
        },
    },
    "biofeedback": {
        "dir": "Garmin_HRM_Breathing_Biofeedback",
        "face": "BiofeedbackIcons",
        "px": 26,
        "sw": 2.15,
        "icons": {
            "C": GLYPH_CHEST_POD,
            "H": GLYPH_HEART,
            "R": GLYPH_RECONNECT,
            "W": '<path d="M2.2 12.0C5.2 4.8 8.6 4.8 12.0 12.0C15.4 19.2 18.8 19.2 21.8 12.0" stroke-width="2.3"/>',
            "L": '<circle cx="12" cy="12" r="8.6" stroke-width="2.0"/><circle cx="12" cy="12" r="4.0" stroke-width="2.0"/>',
            "B": '<path d="M13.5 2.5L6.5 13.2h5.2l-1.2 8.3 7.0-10.7h-5.2z" stroke-width="2.0"/>',
            "K": GLYPH_CHECK,
        },
    },
    "mobility": {
        "dir": "Garmin_HRM_Mobility",
        "face": "MobilityIcons",
        "px": 26,
        "sw": 2.15,
        "icons": {
            "C": GLYPH_CHEST_POD,
            "G": '<circle cx="12" cy="12" r="8.8" stroke-width="2.0"/><path d="M3.4 12h17.2M12 3.2a13.2 13.2 0 0 1 0 17.6M12 3.2a13.2 13.2 0 0 0 0 17.6" stroke-width="1.7"/>',
            "H": GLYPH_HEART,
            "R": GLYPH_RECONNECT,
            "K": GLYPH_CHECK,
        },
    },
    "cycling": {
        "dir": "Garmin_HRM_Cycling",
        "face": "CyclingIcons",
        "px": 26,
        "sw": 2.15,
        "icons": {
            "C": GLYPH_CHEST_POD,
            "G": GLYPH_GPS_TARGET,
            "H": GLYPH_HEART,
            "U": GLYPH_ASCENT,
            "V": GLYPH_DESCENT,
        },
    },
}


def main():
    parser = argparse.ArgumentParser(description="Generate per-app halo-free 8-bit grayscale BMFont icon atlases.")
    parser.add_argument(
        "--app",
        default="all",
        choices=["all", "walk", "4x4", "biofeedback", "mobility", "cycling"],
        help="Target app atlas to generate (default: all)",
    )
    args = parser.parse_args()
    targets = list(APP_SPECS.keys()) if args.app == "all" else [args.app]
    for key in targets:
        spec = APP_SPECS[key]
        out_dir = ROOT / spec["dir"] / "resources" / "fonts"
        w, h, count = write_fnt(out_dir, spec["face"], "icons24", spec["px"], spec["icons"], spec["sw"])
        print(f"[{key}] Generated {spec['dir']}/resources/fonts/icons24.{{png,fnt}} ({count} glyphs, {w}x{h}, {spec['px']}px)")


if __name__ == "__main__":
    main()
