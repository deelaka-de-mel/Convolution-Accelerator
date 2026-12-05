"""Filter a 512x512 color image with the DE2-115 convolution accelerator."""

import argparse
import math
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from PIL import Image, ImageOps


FRAME_SIZE = (512, 512)
RESULT_SIZE = (510, 510)
VALID_CROP = (1, 1, 511, 511)
SHARPEN = [0, -1, 0, -1, 5, -1, 0, -1, 0]


def filter_channel(sender, args, channel, workdir, label):
    print(f"Sending {label} channel on {args.port}", flush=True)
    raw_input = workdir / "input.bin"
    raw_input.write_bytes(channel.tobytes())
    preview = workdir / "result.png"
    command = [
        sys.executable, str(sender),
        "--port", args.port,
        "--baud", str(args.baud),
        "--image", str(raw_input),
        "--output", str(preview),
        "--weights", *map(str, args.weights),
        "--shift", str(args.shift),
        "--chunk", str(args.chunk),
        "--pause", str(args.pause),
    ]
    subprocess.run(command, check=True)
    with Image.open(preview) as result:
        if result.mode != "L" or result.size != RESULT_SIZE:
            raise ValueError(f"Expected an 8-bit grayscale {RESULT_SIZE} FPGA result")
        return result.copy()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path, help="Original color image")
    parser.add_argument("--output", type=Path, default=Path("output/color_filtered.png"))
    parser.add_argument("--port", required=True, help="Serial port, e.g. COM7")
    parser.add_argument("--mode", choices=("luma", "rgb"), default="luma",
                        help="Filter brightness only (default) or all three RGB channels")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--chunk", type=int, default=16, help="Bytes per UART write")
    parser.add_argument("--pause", type=float, default=0.015, help="Seconds between writes")
    parser.add_argument("--weights", type=int, nargs=9, default=SHARPEN, metavar="W",
                        help="Nine signed 8-bit weights (default: sharpen)")
    parser.add_argument("--shift", type=int, default=0)
    args = parser.parse_args()

    if any(not -128 <= weight <= 127 for weight in args.weights):
        parser.error("weights must be in [-128, 127]")
    if not 0 <= args.shift <= 31:
        parser.error("shift must be in [0, 31]")
    if args.baud < 1 or args.chunk < 1 or not math.isfinite(args.pause) or args.pause < 0:
        parser.error("baud and chunk must be positive, and pause must be finite and nonnegative")
    if args.image.resolve() == args.output.resolve():
        parser.error("input and output must be different files")

    sender = Path(__file__).resolve().with_name("send_image.py")
    if not sender.is_file():
        sender = Path.cwd() / "scripts" / "send_image.py"
    if not sender.is_file():
        parser.error("place this file next to send_image.py or run it from the 512 project folder")

    try:
        with Image.open(args.image) as source:
            image = ImageOps.exif_transpose(source).convert("RGB")
            image = image.resize(FRAME_SIZE, Image.Resampling.LANCZOS)

        with TemporaryDirectory(prefix="fpga-color-") as temp_dir:
            workdir = Path(temp_dir)
            if args.mode == "rgb":
                channels = [
                    filter_channel(sender, args, channel, workdir, label)
                    for label, channel in zip("RGB", image.split())
                ]
                result = Image.merge("RGB", channels)
            else:
                y, cb, cr = image.convert("YCbCr").split()
                filtered_y = filter_channel(sender, args, y, workdir, "Y")
                result = Image.merge(
                    "YCbCr", (filtered_y, cb.crop(VALID_CROP), cr.crop(VALID_CROP))
                ).convert("RGB")

        args.output.parent.mkdir(parents=True, exist_ok=True)
        result.save(args.output)
    except subprocess.CalledProcessError as exc:
        raise SystemExit("UART transfer failed. Press KEY0 to reset the FPGA before retrying.") from exc
    except (OSError, ValueError) as exc:
        raise SystemExit(str(exc)) from exc

    print(f"Saved {args.output} ({result.width}x{result.height}, {args.mode})")


if __name__ == "__main__":
    main()
