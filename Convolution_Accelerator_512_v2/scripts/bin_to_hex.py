#!/usr/bin/env python3
"""Convert a RV32 ELF-derived raw binary to one 32-bit little-endian word per line."""
import argparse
import pathlib


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=pathlib.Path)
    parser.add_argument("output", type=pathlib.Path)
    parser.add_argument("--bytes", type=int, default=65536)
    args = parser.parse_args()
    blob = args.binary.read_bytes()
    if args.bytes % 4 or len(blob) > args.bytes:
        raise ValueError("Binary does not fit or requested size is not word aligned")
    blob = blob.ljust(args.bytes, b"\0")
    words = [int.from_bytes(blob[i:i + 4], "little") for i in range(0, len(blob), 4)]
    args.output.write_text("".join(f"{word:08x}\n" for word in words))
    print(f"Created {args.output}, {len(words)} words")


if __name__ == "__main__":
    main()
