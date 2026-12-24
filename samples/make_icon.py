#!/usr/bin/env python3
"""Generates the AdScan app icon (1024x1024 PNG, no alpha) with no third-party libraries."""
import math
import struct
import sys
import zlib

SIZE = 1024


def smoothstep(edge0, edge1, x):
    if edge0 == edge1:
        return 1.0 if x >= edge1 else 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def mix(a, b, t):
    return a + (b - a) * t


def dist_segment(px, py, ax, ay, bx, by):
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    length2 = vx * vx + vy * vy
    t = 0.0 if length2 == 0 else max(0.0, min(1.0, (wx * vx + wy * vy) / length2))
    cx, cy = ax + t * vx, ay + t * vy
    return math.hypot(px - cx, py - cy)


def sd_box(px, py, cx, cy, half_w, half_h, radius):
    dx = abs(px - cx) - (half_w - radius)
    dy = abs(py - cy) - (half_h - radius)
    outside = math.hypot(max(dx, 0.0), max(dy, 0.0))
    inside = min(max(dx, dy), 0.0)
    return outside + inside - radius


def icon_pixel(x, y):
    # Deep indigo background with a soft blue glow behind the lens.
    r, g, b = (0.145, 0.125, 0.510)
    glow = 1.0 - smoothstep(-1.2, 1.2, math.hypot(x - 500.0, y - 470.0) - 360.0)
    r = mix(r, 0.278, glow)
    g = mix(g, 0.247, glow)
    b = mix(b, 0.780, glow)

    white = (0.98, 0.98, 1.0)
    coverage = 0.0

    # Magnifying lens ring.
    lens_d = abs(math.hypot(x - 464.0, y - 452.0) - 188.0) - 36.0
    coverage = max(coverage, 1.0 - smoothstep(-1.2, 1.2, lens_d))

    # Lens handle.
    handle_d = dist_segment(x, y, 606.0, 598.0, 770.0, 762.0) - 38.0
    coverage = max(coverage, 1.0 - smoothstep(-1.2, 1.2, handle_d))

    # Bar chart inside the lens (three bars, baseline at y = 536).
    bar1 = sd_box(x, y, 398.0, 488.0, 28.0, 48.0, 10.0)
    bar2 = sd_box(x, y, 462.0, 464.0, 28.0, 72.0, 10.0)
    bar3 = sd_box(x, y, 526.0, 440.0, 28.0, 96.0, 10.0)
    coverage = max(coverage, 1.0 - smoothstep(-1.2, 1.2, min(bar1, bar2, bar3)))

    r = mix(r, white[0], coverage)
    g = mix(g, white[1], coverage)
    b = mix(b, white[2], coverage)

    return (
        int(max(0.0, min(1.0, r)) * 255),
        int(max(0.0, min(1.0, g)) * 255),
        int(max(0.0, min(1.0, b)) * 255),
    )


def write_png(path, rows):
    raw = b"".join(b"\x00" + bytes(row) for row in rows)

    def chunk(tag, data):
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as handle:
        handle.write(png)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "AppIcon.png"
    rows = []
    for y in range(SIZE):
        row = []
        for x in range(SIZE):
            row.extend(icon_pixel(x + 0.5, y + 0.5))
        rows.append(row)
    write_png(out, rows)
    print("wrote", out)


if __name__ == "__main__":
    main()
