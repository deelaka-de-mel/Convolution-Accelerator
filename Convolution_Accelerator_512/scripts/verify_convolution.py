"""Check a 256x256 image's 3x3 FPGA convolution against an exact CPU model.

Examples:
  python scripts/verify_convolution.py --weights -1 -1 -1 -1 8 -1 -1 -1 -1 --shift 0
  python scripts/verify_convolution.py --output output/blurred.bin --weights 1 2 1 2 4 2 1 2 1 --shift 4

Input is raw row-major 8-bit unsigned pixels. Output is raw row-major 8-bit
unsigned 254x254 pixels. The quantization matches rtl/quantizer.sv:
symmetric rounding to nearest, ties away from zero, followed by clamping.
"""

import argparse
from pathlib import Path

WIDTH = HEIGHT = 512
OUTPUT_WIDTH = WIDTH - 2
OUTPUT_HEIGHT = HEIGHT - 2


def quantize(accumulator: int, shift: int) -> int:
    if shift == 0:
        scaled = accumulator
    elif shift > 20:
        scaled = 0
    else:
        magnitude = (abs(accumulator) + (1 << (shift - 1))) >> shift
        scaled = -magnitude if accumulator < 0 else magnitude
    return max(0, min(255, scaled))


def reference_convolution(image: bytes, weights: list[int], shift: int) -> bytes:
    if len(image) != WIDTH * HEIGHT:
        raise ValueError(f"Image contains {len(image)} bytes; expected {WIDTH * HEIGHT}")
    output = bytearray(OUTPUT_WIDTH * OUTPUT_HEIGHT)
    for r in range(OUTPUT_HEIGHT):
        for c in range(OUTPUT_WIDTH):
            acc = 0
            for kr in range(3):
                row_offset = (r + kr) * WIDTH + c
                for kc in range(3):
                    acc += image[row_offset + kc] * weights[kr * 3 + kc]
            output[r * OUTPUT_WIDTH + c] = quantize(acc, shift)
    return bytes(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", type=Path, default=Path("images/image.bin"))
    parser.add_argument("--output", type=Path, default=Path("output/result.bin"))
    parser.add_argument("--weights", nargs=9, type=int,
                        default=[0, 0, 0, 0, 1, 0, 0, 0, 0], metavar="W")
    parser.add_argument("--shift", type=int, default=0)
    parser.add_argument("--save-reference", type=Path, default=Path("output/reference.png"))
    args = parser.parse_args()

    if not all(-128 <= w <= 127 for w in args.weights):
        parser.error("All nine weights must be signed 8-bit integers [-128,127]")
    if not 0 <= args.shift <= 31:
        parser.error("--shift must be 0..31")

    expected = reference_convolution(args.image.read_bytes(), args.weights, args.shift)
    actual = args.output.read_bytes()
    if len(actual) != OUTPUT_WIDTH * OUTPUT_HEIGHT:
        parser.error(f"Result contains {len(actual)} bytes; expected {OUTPUT_WIDTH * OUTPUT_HEIGHT}")

    differences = [(index, exp, got) for index, (exp, got)
                   in enumerate(zip(expected, actual)) if exp != got]
    total = len(expected)
    print(f"Kernel: {args.weights}, SHIFT={args.shift}")
    print(f"Compared {total:,} output pixels")
    print(f"Exact matches: {total - len(differences):,} / {total:,}")
    print(f"Mismatches: {len(differences):,}")
    if differences:
        max_error = max(abs(exp - got) for _, exp, got in differences)
        print(f"Maximum absolute error: {max_error}")
        print("First mismatches (row, col, expected, actual):")
        for index, exp, got in differences[:12]:
            print(f"  ({index // OUTPUT_WIDTH}, {index % OUTPUT_WIDTH}): {exp}, {got}")

    try:
        from PIL import Image
    except ImportError:
        print("Install Pillow to save a reference PNG (python -m pip install pillow)")
    else:
        args.save_reference.parent.mkdir(parents=True, exist_ok=True)
        Image.frombytes("L", (OUTPUT_WIDTH, OUTPUT_HEIGHT), expected).save(args.save_reference)
        print(f"Reference image: {args.save_reference}")

    if differences:
        raise SystemExit("FAIL: FPGA result differs from RTL-equivalent reference")
    print("PASS: Every output pixel matches the reference")


if __name__ == "__main__":
    main()
