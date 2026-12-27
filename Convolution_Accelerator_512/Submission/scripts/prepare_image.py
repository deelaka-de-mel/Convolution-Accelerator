from pathlib import Path
from PIL import Image
import argparse

IMAGE_WIDTH = 512
IMAGE_HEIGHT = 512

PROJECT_ROOT = Path(__file__).resolve().parent.parent

def prepare_image(input_path):

    input_path = Path(input_path)

    output_dir = PROJECT_ROOT / "images"
    output_dir.mkdir(exist_ok=True)

    image = Image.open(input_path)

    # Convert RGB image to 8-bit grayscale
    image = image.convert("L")

    # Resize to 256x256
    image = image.resize(
        (IMAGE_WIDTH, IMAGE_HEIGHT),
        Image.Resampling.LANCZOS
    )

    # Save preview
    preview_path = output_dir / "input_preview.png"
    image.save(preview_path)

    # Save raw pixel bytes
    binary_path = output_dir / "image.bin"
    pixel_data = image.tobytes()
    binary_path.write_bytes(pixel_data)

    assert len(pixel_data) == 262144

    print("Image prepared successfully!")
    print(f"Dimensions: {IMAGE_WIDTH} x {IMAGE_HEIGHT}")
    print(f"Pixels: {len(pixel_data)}")
    print(f"Binary file: {binary_path}")
    print(f"Preview: {preview_path}")


if __name__ == "__main__":

    parser = argparse.ArgumentParser()

    parser.add_argument(
        "image",
        help="Path to input image"
    )

    args = parser.parse_args()

    prepare_image(args.image)