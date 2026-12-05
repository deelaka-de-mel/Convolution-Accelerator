#!/usr/bin/env python3
"""Pure Python reference for one valid 3x3 signed-kernel convolution.

Usage: python host/reference_filter.py input.pgm golden.pgm --weights 0 -1 0 -1 5 -1 0 -1 0 --shift 2
       (--size defaults to 512 and must match the image / FPGA build)
"""
import argparse
import pathlib
from transfer_image import load_pgm


def apply_filter(pixels, weights, shift, size=512):
    out = size - 2
    output = bytearray(out * out)
    for y in range(out):
        for x in range(out):
            total = sum(weights[3 * ky + kx] * pixels[(y + ky) * size + x + kx]
                        for ky in range(3) for kx in range(3))
            if shift:
                magnitude = (abs(total) + (1 << (shift - 1))) >> shift
                total = magnitude if total >= 0 else -magnitude
            output[y * out + x] = max(0, min(255, total))
    return output


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('input', type=pathlib.Path)
    parser.add_argument('output', type=pathlib.Path)
    parser.add_argument('--size', type=int, default=512)
    parser.add_argument('--weights', nargs=9, type=int, default=[0,0,0,0,1,0,0,0,0])
    parser.add_argument('--shift', type=int, default=0)
    args = parser.parse_args()
    if not 0 <= args.shift <= 31 or any(not -128 <= w <= 127 for w in args.weights):
        parser.error('Invalid quantization settings')
    result = apply_filter(load_pgm(args.input, args.size), args.weights, args.shift, args.size)
    out = args.size - 2
    args.output.write_bytes(f'P5\n{out} {out}\n255\n'.encode() + result)
    print(f'Wrote {args.output}')


if __name__ == '__main__':
    main()
