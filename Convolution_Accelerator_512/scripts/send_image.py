"""Transfer a 256x256 grayscale image to the PicoRV32 CNN SoC over UART.

Firmware protocol:
    TX: 0xA5 + nine signed int8 weights + one shift + 65536 image bytes
    RX: 0x5A + 64516 result bytes, or 0xEE on accelerator error
"""

import argparse
import time
from pathlib import Path

WIDTH = 256
HEIGHT = 256
IMAGE_BYTES = WIDTH * HEIGHT
RESULT_WIDTH = WIDTH - 2
RESULT_HEIGHT = HEIGHT - 2
RESULT_BYTES = RESULT_WIDTH * RESULT_HEIGHT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True, help="Serial port, e.g. COM5")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--image", type=Path, default=Path("images/image.bin"))
    parser.add_argument("--output", type=Path, default=Path("output/result.png"))
    parser.add_argument("--weights", nargs=9, type=int,
                        default=[0, 0, 0, 0, 1, 0, 0, 0, 0],
                        metavar="W", help="Nine signed 8-bit kernel weights")
    parser.add_argument("--shift", type=int, default=0)
    parser.add_argument("--chunk", type=int, default=16,
                        help="Pixels per write (default: 16)")
    parser.add_argument("--pause", type=float, default=0.015,
                        help="Seconds to pause between writes (default: 0.015)")
    parser.add_argument("--timeout", type=float, default=90.0,
                        help="Timeout in seconds for response and each read")
    args = parser.parse_args()

    if any(w < -128 or w > 127 for w in args.weights):
        parser.error("each weight must be in [-128, 127]")
    if not 0 <= args.shift <= 31:
        parser.error("shift must be in [0, 31]")
    if args.chunk < 1 or args.pause < 0:
        parser.error("chunk must be positive and pause must be nonnegative")

    image = args.image.read_bytes()
    if len(image) != IMAGE_BYTES:
        parser.error(f"{args.image} has {len(image)} bytes; expected {IMAGE_BYTES}")

    try:
        import serial
    except ImportError as exc:
        raise SystemExit("Install pyserial first: python -m pip install pyserial") from exc

    header = bytes([0xA5]) + bytes(w & 0xFF for w in args.weights) + bytes([args.shift])
    print(f"Opening {args.port} at {args.baud} baud (8N1)")
    with serial.Serial(
    args.port,
    args.baud,
    timeout=1,
    write_timeout=30
    ) as port:

        print("Waiting for ESP32 to initialize...")

        time.sleep(3)

        port.reset_input_buffer()
        port.reset_output_buffer()

        print("Sending command header...")

        port.write(header)
        port.flush()

        print(f"Sending {IMAGE_BYTES} image bytes...")
        for offset in range(0, IMAGE_BYTES, args.chunk):
            port.write(image[offset:offset + args.chunk])
            port.flush()
            if args.pause:
                time.sleep(args.pause)
            if offset % 8192 < args.chunk:
                print(f"  {min(offset + args.chunk, IMAGE_BYTES)}/{IMAGE_BYTES}")

        deadline = time.monotonic() + args.timeout
        marker = b""
        while not marker and time.monotonic() < deadline:
            marker = port.read(1)
        if marker == b"\xEE":
            raise SystemExit("FPGA reported an accelerator error (0xEE)")
        if marker != b"\x5A":
            raise SystemExit("Timed out waiting for FPGA success marker (0x5A)")

        print(f"Receiving {RESULT_BYTES} output pixels...")
        result = bytearray()
        deadline = time.monotonic() + args.timeout
        while len(result) < RESULT_BYTES:
            block = port.read(min(4096, RESULT_BYTES - len(result)))
            if block:
                result.extend(block)
                deadline = time.monotonic() + args.timeout
            elif time.monotonic() >= deadline:
                raise SystemExit(f"UART receive timed out at {len(result)}/{RESULT_BYTES} bytes")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    binary_path = args.output.with_suffix(".bin")
    binary_path.write_bytes(result)
    try:
        from PIL import Image
    except ImportError as exc:
        raise SystemExit(f"Saved raw output at {binary_path}; install Pillow to create PNG") from exc
    Image.frombytes("L", (RESULT_WIDTH, RESULT_HEIGHT), bytes(result)).save(args.output)
    print(f"Saved {args.output} and {binary_path}")


if __name__ == "__main__":
    main()
