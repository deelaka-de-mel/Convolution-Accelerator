#!/usr/bin/env python3
"""Send 256x256 P5 PGM to DE2-115 RS-232, save 254x254 filtered PGM."""
import argparse
import pathlib
import time


def load_pgm(path):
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
    if (magic, width, height, vmax) != (b'P5', 256, 256, 255):
        raise ValueError('Expected 8-bit binary PGM (P5), 256x256, max=255')
    if pos >= len(blob) or blob[pos] not in b' \r\n\t':
        raise ValueError('PGM header missing whitespace after max value')
    # P5 has exactly one whitespace separator before raster bytes; do not
    # strip arbitrary whitespace because pixel 0 may itself be 0x20 or 0x0A.
    if blob[pos:pos + 2] == b'\r\n':
        pos += 2
    else:
        pos += 1
    pixels = blob[pos:]
    if len(pixels) != 256 * 256:
        raise ValueError(f'Pixel payload has {len(pixels)} bytes instead of 65536')
    return pixels


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('input', type=pathlib.Path, help='256x256 grayscale P5 .pgm')
    parser.add_argument('output', type=pathlib.Path, help='254x254 output P5 .pgm')
    parser.add_argument('--port', required=True, help='COM4, /dev/ttyUSB0, etc.')
    parser.add_argument('--baud', type=int, default=115200)
    parser.add_argument('--weights', nargs=9, type=int, default=[0,0,0,0,1,0,0,0,0],
                        help='nine signed 8-bit weights (row-major), default identity')
    parser.add_argument('--shift', type=int, default=0)
    args = parser.parse_args()
    if any(not -128 <= w <= 127 for w in args.weights) or not (0 <= args.shift <= 31):
        parser.error('Weights must be signed 8-bit; shift must be 0..31')
    pixels = load_pgm(args.input)
    packet = bytes([0xA5]) + bytes(w & 255 for w in args.weights) + bytes([args.shift]) + pixels

    try:
        import serial
    except ImportError as e:
        raise SystemExit('Install pyserial using: python -m pip install pyserial') from e
    with serial.Serial(args.port, args.baud, timeout=40, write_timeout=40) as port:
        time.sleep(0.3)
        port.reset_input_buffer()
        start = time.monotonic()
        port.write(packet)
        port.flush()
        print(f'Sent {len(packet)} bytes in {time.monotonic()-start:.2f} seconds.')
        marker = port.read(1)
        if marker == b'\xee':
            raise RuntimeError('Accelerator signaled ERROR')
        if marker != b'\x5a':
            raise TimeoutError(f'Expected 0x5A from FPGA; got {marker.hex() or "timeout"}')
        needed = 254 * 254
        output = bytearray()
        while len(output) < needed:
            chunk = port.read(needed - len(output))
            if not chunk:
                raise TimeoutError(f'Timed out after {len(output)} of {needed} output bytes')
            output.extend(chunk)
    args.output.write_bytes(b'P5\n254 254\n255\n' + output)
    print(f'Saved {args.output}, total elapsed: {time.monotonic()-start:.2f}s')


if __name__ == '__main__':
    main()
