#!/usr/bin/env python3
"""Generates the AdScan app icon (1024x1024 PNG, no alpha) with no third-party libraries.

Design: full-bleed coral-orange to deep-red vertical gradient, a dark charcoal
radar scope with two thin white rings and a white sweep line, and a white shield
with a charcoal check mark across the bottom of the scope.
"""
import math
import struct
import sys
import zlib

SIZE = 1024


def clamp(value, low, high):
    return max(low, min(high, value))


def smoothstep(edge0, edge1, x):
    if edge0 == edge1:
        return 1.0 if x >= edge1 else 0.0
    t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def mix(a, b, t):
    return a + (b - a) * t


def dist_segment(px, py, ax, ay, bx, by):
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    length2 = vx * vx + vy * vy
    t = 0.0 if length2 == 0 else clamp((wx * vx + wy * vy) / length2, 0.0, 1.0)
    cx, cy = ax + t * vx, ay + t * vy
    return math.hypot(px - cx, py - cy)


# Radar scope geometry.
SCOPE_CX, SCOPE_CY, SCOPE_R = 512.0, 424.0, 300.0
RING_RADII = (102.0, 198.0)
RING_HALF = 7.0
SWEEP_ANGLE = math.radians(-40.0)
SWEEP_END_X = SCOPE_CX + math.cos(SWEEP_ANGLE) * 276.0
SWEEP_END_Y = SCOPE_CY + math.sin(SWEEP_ANGLE) * 276.0
SWEEP_HALF = 11.0
HUB_R = 26.0

# Shield geometry.
SHIELD_CX = 512.0
SHIELD_TOP = 656.0
SHIELD_SHOULDER = 770.0
SHIELD_BOTTOM = 928.0
SHIELD_HALF_W = 128.0
SHIELD_CORNER = 44.0
SHIELD_TAPER = 0.65

# Check mark geometry.
CHECK_HALF = 17.0
CHECK_POINTS = ((466.0, 792.0), (502.0, 828.0), (566.0, 750.0))


def shield_half_width(y):
    """Half width of the shield at y, and its slope (d half-width / dy)."""
    if y < SHIELD_TOP or y > SHIELD_BOTTOM:
        return 0.0, 0.0
    if y < SHIELD_TOP + SHIELD_CORNER:
        dy = SHIELD_TOP + SHIELD_CORNER - y
        root = math.sqrt(max(0.0, SHIELD_CORNER * SHIELD_CORNER - dy * dy))
        half = SHIELD_HALF_W - SHIELD_CORNER + root
        slope = 0.0 if root < 1e-6 else dy / root
        return half, slope
    if y <= SHIELD_SHOULDER:
        return SHIELD_HALF_W, 0.0
    u = clamp((y - SHIELD_SHOULDER) / (SHIELD_BOTTOM - SHIELD_SHOULDER), 0.0, 0.999)
    one_minus = 1.0 - u * u
    half = SHIELD_HALF_W * (one_minus ** SHIELD_TAPER)
    slope = (
        SHIELD_HALF_W
        * SHIELD_TAPER
        * (one_minus ** (SHIELD_TAPER - 1.0))
        * (-2.0 * u)
        / (SHIELD_BOTTOM - SHIELD_SHOULDER)
    )
    return half, slope


def shield_sdf(px, py):
    """Approximate signed distance to the shield edge (negative inside)."""
    dx = abs(px - SHIELD_CX)
    if py < SHIELD_TOP:
        return math.hypot(dx - (SHIELD_HALF_W - SHIELD_CORNER), SHIELD_TOP - py)
    if py > SHIELD_BOTTOM:
        return math.hypot(dx, py - SHIELD_BOTTOM)
    half, slope = shield_half_width(py)
    return (dx - half) / math.sqrt(1.0 + slope * slope)


def icon_pixel(x, y):
    # Full-bleed vertical gradient: coral-orange at the top to deep red at the bottom.
    t = smoothstep(0.0, 1.0, y / SIZE)
    r = mix(0.98, 0.66, t)
    g = mix(0.48, 0.09, t)
    b = mix(0.27, 0.16, t)

    # Dark charcoal radar scope disc.
    scope_d = math.hypot(x - SCOPE_CX, y - SCOPE_CY) - SCOPE_R
    scope_cov = 1.0 - smoothstep(-1.0, 1.0, scope_d)
    r = mix(r, 0.125, scope_cov)
    g = mix(g, 0.137, scope_cov)
    b = mix(b, 0.157, scope_cov)

    # White elements inside the scope: two thin rings, the sweep line and the hub.
    radius = math.hypot(x - SCOPE_CX, y - SCOPE_CY)
    white = 0.0
    for ring_r in RING_RADII:
        white = max(white, 1.0 - smoothstep(-1.0, 1.0, abs(radius - ring_r) - RING_HALF))
    white = max(
        white,
        1.0
        - smoothstep(
            -1.0,
            1.0,
            dist_segment(x, y, SCOPE_CX, SCOPE_CY, SWEEP_END_X, SWEEP_END_Y) - SWEEP_HALF,
        ),
    )
    white = max(white, 1.0 - smoothstep(-1.0, 1.0, radius - HUB_R))
    r = mix(r, 1.0, white)
    g = mix(g, 1.0, white)
    b = mix(b, 1.0, white)

    # White shield over the bottom of the scope.
    shield_cov = 1.0 - smoothstep(-1.0, 1.0, shield_sdf(x, y))
    r = mix(r, 1.0, shield_cov)
    g = mix(g, 1.0, shield_cov)
    b = mix(b, 1.0, shield_cov)

    # Charcoal check mark inside the shield.
    check_d = min(
        dist_segment(x, y, CHECK_POINTS[0][0], CHECK_POINTS[0][1], CHECK_POINTS[1][0], CHECK_POINTS[1][1]),
        dist_segment(x, y, CHECK_POINTS[1][0], CHECK_POINTS[1][1], CHECK_POINTS[2][0], CHECK_POINTS[2][1]),
    ) - CHECK_HALF
    check_cov = 1.0 - smoothstep(-1.0, 1.0, check_d)
    r = mix(r, 0.125, check_cov)
    g = mix(g, 0.137, check_cov)
    b = mix(b, 0.157, check_cov)

    return (
        int(clamp(r, 0.0, 1.0) * 255),
        int(clamp(g, 0.0, 1.0) * 255),
        int(clamp(b, 0.0, 1.0) * 255),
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
