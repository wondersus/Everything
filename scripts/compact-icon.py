"""Recompress the PNG image data in the generated brand assets without changing pixels."""

import argparse
from pathlib import Path
import struct
import zlib


PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def compress_png(image):
    offset = len(PNG_SIGNATURE)
    first_idat = end_idat = None
    parts = []
    while offset < len(image):
        length, kind = struct.unpack_from(">I4s", image, offset)
        end = offset + 12 + length
        if end > len(image):
            raise ValueError("Truncated PNG chunk")
        if kind == b"IDAT":
            if first_idat is None:
                first_idat = offset
            elif end_idat != offset:
                raise ValueError("PNG image data is not consecutive")
            end_idat = end
            parts.append(image[offset + 8:end - 4])
        offset = end
    if first_idat is None:
        raise ValueError("Missing PNG image data")
    scanlines = zlib.decompress(b"".join(parts))
    compressed = zlib.compress(scanlines, level=9)
    body = b"IDAT" + compressed
    chunk = struct.pack(">I", len(compressed)) + body + struct.pack(">I", zlib.crc32(body))
    if len(chunk) >= end_idat - first_idat:
        return image
    return image[:first_idat] + chunk + image[end_idat:]


def compress_icns(icon):
    header, length = struct.unpack_from(">4sI", icon)
    if header != b"icns" or length != len(icon):
        raise ValueError("Invalid ICNS header")
    offset = 8
    entries = []
    while offset < len(icon):
        kind, size = struct.unpack_from(">4sI", icon, offset)
        if size < 8 or offset + size > len(icon):
            raise ValueError("Invalid ICNS chunk size")
        if kind == b"TOC ":
            raise ValueError("ICNS table of contents would need to be rebuilt")
        payload = icon[offset + 8:offset + size]
        if payload.startswith(PNG_SIGNATURE):
            payload = compress_png(payload)
        entries.append(struct.pack(">4sI", kind, 8 + len(payload)) + payload)
        offset += size
    body = b"".join(entries)
    return struct.pack(">4sI", b"icns", 8 + len(body)) + body


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    raw = args.source.read_bytes()
    compressed = compress_png(raw) if raw.startswith(PNG_SIGNATURE) else compress_icns(raw)
    args.destination.write_bytes(compressed)
    print(f"{args.destination.name}: {len(raw):,} → {len(compressed):,} bytes")


if __name__ == "__main__":
    main()
