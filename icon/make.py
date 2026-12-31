#!/usr/bin/env python3
# Needs rsvg-convert and Pillow
import io
import os
import struct
import subprocess

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
DARK, BLUE, WHITE, GRAY = "#2A2F37", "#3B8EEA", "#EEF2F7", "#8E99A8"


def both(d, color):
    return f'<path d="{d}" fill="{color}"/><path transform="matrix(-1 0 0 1 24 0)" d="{d}" fill="{color}"/>'


BODY = "M12 1.9 C14.1 1.9 14.9 4.9 14.9 8 V19 L14.2 20.6 H9.8 L9.1 19 V8 C9.1 4.9 9.9 1.9 12 1.9 Z"
SHUTTLE = (
    both("M12 5.6 H9.6 C9.5 8.6 8.5 10.4 6.8 12 L2.7 15.5 Q2.2 16 2.2 16.7 V19.6 Q2.2 20.2 2.8 20.2 H12 Z", BLUE)
    + both("M2 17.75 H9.3 V18.35 H2 Z", DARK)
    + both("M10.1 19.4 H11.7 L11.9 21.9 H9.7 Z", GRAY)
    + f'<path d="{BODY}" fill="none" stroke="{DARK}" stroke-width="1"/>'
    + f'<path d="{BODY}" fill="{WHITE}"/>'
    + f'<path d="M12 4.6 C13 4.6 13.5 5.7 13.6 7.3 Q13.6 7.9 13 7.8 Q12 7.6 11 7.8 Q10.4 7.9 10.4 7.3 C10.5 5.7 11 4.6 12 4.6 Z" fill="{DARK}"/>'
)


# Edges on whole pixels at 16, 24, and 32
def small(size):
    line, edge = {16: 1.5, 24: 1}.get(size, 0.75), 24 / size
    body = "M12 1.5 C14.2 1.5 15 4 15 7.5 V22.5 H9 V7.5 C9 4 9.8 1.5 12 1.5 Z"
    return (
        both("M12 6 H9 V10.5 L3 15 V21 H12 Z", BLUE)
        + both(f"M3 18 H9 V{18 + line} H3 Z", DARK)
        + f'<path d="{body}" fill="{WHITE}" stroke="{DARK}" stroke-width="{2 * edge}" paint-order="stroke"/>'
        + f'<path d="M10.5 9 V7 Q10.5 5 12 5 Q13.5 5 13.5 7 V9 Z" fill="{DARK}"/>'
    )


def svg(margin, scale, drawing):
    side = 24 - 2 * margin
    k = scale * side / 24
    at = 12 - 12 * k
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 24 24">'
            f'<g transform="translate({at:.3f} {at:.3f}) scale({k:.4f})">{drawing}</g></svg>\n')


def png(size, margin=0.5):
    if size <= 32:
        text = svg(0, 1, small(size))
    else:
        text = svg(margin, 1.12, SHUTTLE)
    return subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size)], input=text.encode(), capture_output=True, check=True).stdout


def dib(size):
    rgba = Image.open(io.BytesIO(png(size))).convert("RGBA").transpose(Image.Transpose.FLIP_TOP_BOTTOM)
    mask = bytes((size + 31) // 32 * 4 * size)
    return struct.pack("<IiiHHIIiiII", 40, size, size * 2, 1, 32, 0, size * size * 4, 0, 0, 0, 0) + rgba.tobytes("raw", "BGRA") + mask


def ico(sizes):
    images = [(s, png(s) if s == 256 else dib(s)) for s in sizes]
    head, at = struct.pack("<HHH", 0, 1, len(images)), 6 + 16 * len(images)
    for s, d in images:
        head += struct.pack("<BBBBHHII", s % 256, s % 256, 0, 0, 1, 32, len(d), at)
        at += len(d)
    return head + b"".join(d for _, d in images)


def icns():
    kinds = {"icp4": 16, "icp5": 32, "ic11": 32, "ic12": 64, "ic07": 128, "ic13": 256, "ic08": 256, "ic14": 512, "ic09": 512, "ic10": 1024}
    body = b""
    for kind, size in kinds.items():
        d = png(size, 1.5)
        body += kind.encode() + struct.pack(">I", len(d) + 8) + d
    return b"icns" + struct.pack(">I", len(body) + 8) + body


for name, data in (("svg", svg(0.5, 1.12, SHUTTLE).encode()), ("ico", ico([16, 24, 32, 48, 64, 128, 256])), ("icns", icns())):
    with open(os.path.join(HERE, "cadz." + name), "wb") as f:
        f.write(data)
