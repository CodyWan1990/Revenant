#!/usr/bin/env python3
"""List clipboard images and read PNG dimensions without decoding pixels."""

import json
import os
import re
import struct
import sys
import zlib

NAME = re.compile(r"(\d+)-[0-9a-f]+\.(\w+)", re.ASCII)
MIMES = {"png": "image/png", "jpg": "image/jpeg", "webp": "image/webp",
         "gif": "image/gif", "bmp": "image/bmp"}


def png_size(path):
    try:
        with open(path, "rb") as image:
            header = image.read(33)
    except OSError:
        return {}
    if len(header) != 33 or header[:16] != b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR":
        return {}
    width, height = struct.unpack_from(">II", header, 16)
    if not (0 < width < 2**31 and 0 < height < 2**31):
        return {}
    if zlib.crc32(header[12:29]) != int.from_bytes(header[29:], "big"):
        return {}
    return {"width": width, "height": height}


def entries(directory):
    items = []
    try:
        with os.scandir(directory) as files:
            for file in files:
                match = NAME.fullmatch(file.name)
                if match is None or not file.is_file(follow_symlinks=False):
                    continue
                stamp, extension = match.groups()
                item = {"path": file.path, "time": int(stamp), "mime": MIMES.get(extension, "image/png")}
                if extension == "png":
                    item.update(png_size(file.path))
                items.append(item)
    except FileNotFoundError:
        pass
    return sorted(items, key=lambda item: (-item["time"], item["path"]))


if __name__ == "__main__":
    print(json.dumps({"entries": entries(sys.argv[1])}))
