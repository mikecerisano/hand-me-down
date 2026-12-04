#!/usr/bin/env python3
"""Generates the two test images: a processed scene (TIFF, converted to HEIC by sips)
and a minimal Bayer DNG of a portrait-shaped scene. Both are synthetic and ours."""
import math, struct, subprocess, sys, os

OUT = sys.argv[1]

def scene(u, v):
    """Linear RGB in 0...1.3 for a point (u, v) in 0...1; v grows downward."""
    sky = (0.25 + 0.3 * v, 0.45 + 0.3 * v, 0.9)
    r, g, b = sky
    d = math.hypot(u - 0.75, v - 0.2)
    if d < 0.09:                       # a sun brighter than white, to exercise clipping
        r = g = b = 1.3
    if v > 0.62:                       # grass
        r, g, b = 0.18, 0.42 + 0.1 * math.sin(u * 40), 0.12
    if 0.1 < u < 0.3 and 0.45 < v < 0.8:   # red wall
        r, g, b = 0.75, 0.12, 0.1
    if math.hypot(u - 0.5, v - 0.55) < 0.14:   # a face-coloured disc
        r, g, b = 0.8, 0.55, 0.42
    if 0.62 < u < 0.9 and 0.7 < v < 0.9:   # deep shadow
        r, g, b = 0.03, 0.03, 0.04
    return r, g, b

def ifd_entry(tag, typ, count, value):
    return struct.pack("<HHI4s", tag, typ, count, value)

def tiff(path, width, height, samples, bits, photometric, pixel_bytes, extra):
    """Writes a little-endian single-strip TIFF. extra: list of (tag, type, count, bytes)."""
    entries = [
        (254, 4, 1, struct.pack("<I", 0)), (256, 4, 1, struct.pack("<I", width)),
        (257, 4, 1, struct.pack("<I", height)),
        (258, 3, samples, struct.pack("<" + "H" * samples, *([bits] * samples))),
        (259, 3, 1, struct.pack("<H", 1)), (262, 3, 1, struct.pack("<H", photometric)),
        (273, 4, 1, None), (274, 3, 1, struct.pack("<H", 1)),
        (277, 3, 1, struct.pack("<H", samples)), (278, 4, 1, struct.pack("<I", height)),
        (279, 4, 1, struct.pack("<I", len(pixel_bytes))), (284, 3, 1, struct.pack("<H", 1)),
    ] + extra
    entries.sort(key=lambda e: e[0])
    header = 8
    ifd_size = 2 + 12 * len(entries) + 4
    blob_offset = header + ifd_size
    blobs = b""
    packed = []
    for tag, typ, count, data in entries:
        if tag == 273:
            packed.append((tag, typ, count, None)); continue
        if len(data) <= 4:
            packed.append((tag, typ, count, data.ljust(4, b"\0")))
        else:
            packed.append((tag, typ, count, struct.pack("<I", blob_offset + len(blobs))))
            blobs += data + (b"\0" if len(data) % 2 else b"")
    strip_offset = blob_offset + len(blobs)
    with open(path, "wb") as f:
        f.write(b"II" + struct.pack("<HI", 42, header))
        f.write(struct.pack("<H", len(packed)))
        for tag, typ, count, data in packed:
            f.write(ifd_entry(tag, typ, count, data if data is not None else struct.pack("<I", strip_offset)))
        f.write(struct.pack("<I", 0)); f.write(blobs); f.write(pixel_bytes)

def srational(values):
    return b"".join(struct.pack("<ii", int(round(v * 10000)), 10000) for v in values)

def rational(values):
    return b"".join(struct.pack("<II", int(round(v * 10000)), 10000) for v in values)

# Processed scene, landscape 800x600, 8-bit sRGB-ish.
W, H = 800, 600
rgb = bytearray()
for y in range(H):
    for x in range(W):
        for c in scene(x / W, y / H):
            rgb.append(int(255 * min(1.0, max(0.0, c)) ** (1 / 2.2)))
tif = os.path.join(OUT, "scene.tiff")
tiff(tif, W, H, 3, 8, 2, bytes(rgb), [])
subprocess.run(["sips", "-s", "format", "heic", tif, "--out", os.path.join(OUT, "scene.heic")],
               check=True, stdout=subprocess.DEVNULL)
os.remove(tif)

# Bayer DNG, portrait 600x800, 16-bit RGGB, white level 4095.
W, H = 600, 800
BASELINE = 1.45                 # stops of exposure the developer must add back
UNDER = 2 ** -BASELINE
NEUTRAL = (0.48, 1.0, 0.66)     # what a white object records as under warm indoor light
raw = bytearray()
for y in range(H):
    for x in range(W):
        r, g, b = scene(x / W, y / H)
        # Like a real phone sensor file: recorded dark (to be lifted by BaselineExposure) and
        # un-white-balanced (to be corrected by AsShotNeutral).
        r, g, b = r * NEUTRAL[0] * UNDER, g * NEUTRAL[1] * UNDER, b * NEUTRAL[2] * UNDER
        c = (r, g, g, b)[(y % 2) * 2 + (x % 2)]
        raw += struct.pack("<H", int(64 + min(1.0, c / 1.3) * (4095 - 64)))
matrix = [0.92, -0.30, -0.10, -0.40, 1.22, 0.20, -0.08, 0.20, 0.62]
model = b"SnapshotDrawer Test Sensor\0"
tiff(os.path.join(OUT, "portrait.dng"), W, H, 1, 16, 32803, bytes(raw), [
    (271, 2, 5, b"Test\0"), (272, 2, len(model), model),
    (33421, 3, 2, struct.pack("<HH", 2, 2)), (33422, 1, 4, bytes([0, 1, 1, 2])),
    (50706, 1, 4, bytes([1, 4, 0, 0])), (50707, 1, 4, bytes([1, 1, 0, 0])),
    (50708, 2, len(model), model),
    (50714, 5, 1, rational([64])), (50717, 4, 1, struct.pack("<I", 4095)),
    (50721, 10, 9, srational(matrix)), (50728, 5, 3, rational(NEUTRAL)),
    (50730, 10, 1, srational([BASELINE])),
    (50778, 3, 1, struct.pack("<H", 21)),
])
