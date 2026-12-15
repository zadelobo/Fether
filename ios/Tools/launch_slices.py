# Writes the LaunchPlate/LaunchBar 9-slice rounded rects for the launch skeleton.
# Usage (from ios/): python3 Tools/launch_slices.py Fether/Assets.xcassets
import json, os, struct, sys, zlib
out = sys.argv[1]
def png(path, size, radius, rgb):
    rows = []
    ss = 4
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            cov = 0
            for sy in range(ss):
                for sx in range(ss):
                    px, py = x + (sx + .5) / ss, y + (sy + .5) / ss
                    cx = min(max(px, radius), size - radius)
                    cy = min(max(py, radius), size - radius)
                    if (px - cx) ** 2 + (py - cy) ** 2 <= radius ** 2: cov += 1
            row += bytes(rgb) + bytes([round(255 * cov / ss / ss)])
        rows.append(bytes(row))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) \
        + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b"")
    open(path, "wb").write(data)
specs = {"LaunchPlate": ((29, 32, 38), 6), "LaunchBar": ((38, 42, 49), 3)}
for name, (rgb, r) in specs.items():
    d = os.path.join(out, f"{name}.imageset"); os.makedirs(d, exist_ok=True)
    images = []
    for scale in (2, 3):
        px = r * scale; size = 2 * px + 1
        fn = f"{name}@{scale}x.png"
        png(os.path.join(d, fn), size, px, rgb)
        images.append({"idiom": "universal", "filename": fn, "scale": f"{scale}x",
                       "resizing": {"mode": "9-part", "center": {"mode": "stretch", "width": 1, "height": 1},
                                    "cap-insets": {"top": px, "left": px, "bottom": px, "right": px}}})
    json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, open(os.path.join(d, "Contents.json"), "w"), indent=2)
