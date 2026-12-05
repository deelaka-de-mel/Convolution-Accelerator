#!/usr/bin/env python3
"""Send an NxN P5 PGM to the DE2-115, save the (N-2)x(N-2) filtered PGM.

N is set with --size (default 512) and must match the FPGA build.
"""
import argparse
import pathlib
import time


def load_pgm(path, size=512):
    blob = path.read_bytes()
    pos = 0

    def token():
        nonlocal pos
        while pos < len(blob):
            if blob[pos] == ord('#'):
                while pos < len(blob) and blob[pos] not in b'\r\n':
                    pos += 1
            elif blob[pos] in b' \r\n\t':
                pos += 1
            else:
                break
        start = pos
        while pos < len(blob) and blob[pos] not in b' \r\n\t':
            pos += 1
        return blob[start:pos]

    magic, width, height, vmax = token(), int(token()), int(token()), int(token())
    if (magic, width, height, vmax) != (b'P5', size, size, 255):
        raise ValueError(f'Expected 8-bit binary PGM (P5), {size}x{size}, max=255; '
                         f'got {magic.decode(errors="replace")} {width}x{height} max={vmax}')
    if pos >= len(blob) or blob[pos] not in b' \r\n\t':
        raise ValueError('PGM header missing whitespace after max value')
    # P5 has exactly one whitespace separator before raster bytes; do not
    # strip arbitrary whitespace because pixel 0 may itself be 0x20 or 0x0A.
    if blob[pos:pos + 2] == b'\r\n':
        pos += 2
    else:
        pos += 1
    pixels = blob[pos:]
    if len(pixels) != size * size:
        raise ValueError(f'Pixel payload has {len(pixels)} bytes instead of {size * size}')
    return pixels


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('input', type=pathlib.Path, help='NxN grayscale P5 .pgm')
    parser.add_argument('output', type=pathlib.Path, help='(N-2)x(N-2) output P5 .pgm')
    parser.add_argument('--port', required=True, help='COM4, /dev/ttyUSB0, etc.')
    parser.add_argument('--baud', type=int, default=115200)
    parser.add_argument('--size', type=int, default=512,
                        help='image width = height; must match the FPGA build (default 512)')
    parser.add_argument('--weights', nargs=9, type=int, default=[0,0,0,0,1,0,0,0,0],
                        help='nine signed 8-bit weights (row-major), default identity')
    parser.add_argument('--shift', type=int, default=0)
    args = parser.parse_args()
    if any(not -128 <= w <= 127 for w in args.weights) or not (0 <= args.shift <= 31):
        parser.error('Weights must be signed 8-bit; shift must be 0..31')
    pixels = load_pgm(args.input, args.size)
    packet = bytes([0xA5]) + bytes(w & 255 for w in args.weights) + bytes([args.shift]) + pixels
    out_size = args.size - 2

    # 10 bits per byte on the wire (8N1); allow 2x margin for the send.
    send_seconds = len(packet) * 10 / args.baud
    write_timeout = max(40, 2 * send_seconds)

    try:
        import serial
    except ImportError as e:
        raise SystemExit('Install pyserial using: python -m pip install pyserial') from e
    with serial.Serial(args.port, args.baud, timeout=40, write_timeout=write_timeout) as port:
        time.sleep(0.3)
        port.reset_input_buffer()
        start = time.monotonic()
        print(f'Sending {len(packet)} bytes (~{send_seconds:.0f} s at {args.baud} baud)...')
        port.write(packet)
        port.flush()
        print(f'Sent {len(packet)} bytes in {time.monotonic()-start:.2f} seconds.')
        marker = port.read(1)
        if marker == b'\xee':
            raise RuntimeError('Accelerator signaled ERROR')
        if marker != b'\x5a':
            raise TimeoutError(f'Expected 0x5A from FPGA; got {marker.hex() or "timeout"}')
        needed = out_size * out_size
        output = bytearray()
        while len(output) < needed:
            chunk = port.read(needed - len(output))
            if not chunk:
                raise TimeoutError(f'Timed out after {len(output)} of {needed} output bytes')
            output.extend(chunk)
    args.output.write_bytes(f'P5\n{out_size} {out_size}\n255\n'.encode() + output)
    print(f'Saved {args.output}, total elapsed: {time.monotonic()-start:.2f}s')


if __name__ == '__main__':
    main()
