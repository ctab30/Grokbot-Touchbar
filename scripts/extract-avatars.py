#!/usr/bin/env python3
"""Copies Grok Bot's avatar face sprites out of the locally installed app.

The sprites belong to Grok Bot, so they are not committed to this repo; the build
reads them from your own copy of the app instead. Usage:
    extract-avatars.py <path/to/app.asar> <output dir>
"""
import json, os, struct, sys

ASSETS = "dist/electron-main/menubar-tray/assets"
SHAPES = ["blob", "flower", "pebble"]


def main(asar_path, out_dir):
    with open(asar_path, "rb") as f:
        # asar layout: pickle(uint32 header_size) + pickle(json header) + file data
        _, header_size, _, json_len = struct.unpack("<4I", f.read(16))
        header = json.loads(f.read(json_len))
        base = 8 + header_size

        def entry(path):
            node = header
            for part in path.split("/"):
                node = node["files"][part]
            return node

        os.makedirs(out_dir, exist_ok=True)
        for shape in SHAPES:
            node = entry(f"{ASSETS}/bot-{shape}-face@2x.png")
            f.seek(base + int(node["offset"]))
            with open(os.path.join(out_dir, f"{shape}-strip.png"), "wb") as out:
                out.write(f.read(node["size"]))
    print(f"Extracted {len(SHAPES)} avatar sprites to {out_dir}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
