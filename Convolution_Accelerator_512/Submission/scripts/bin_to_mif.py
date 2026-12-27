from pathlib import Path
import argparse

RAM_BYTES = 64 * 1024
RAM_WORDS = RAM_BYTES // 4


def convert_bin_to_mif(input_file, output_file):

    binary = Path(input_file).read_bytes()

    if len(binary) > RAM_BYTES:
        raise ValueError(
            f"Firmware is {len(binary)} bytes, "
            f"but Program RAM supports only {RAM_BYTES} bytes."
        )

    # Pad firmware to the full 64 KiB capacity
    binary = binary.ljust(RAM_BYTES, b"\x00")

    with open(output_file, "w", encoding="ascii") as mif:

        mif.write("WIDTH=32;\n")
        mif.write("DEPTH=16384;\n")
        mif.write("ADDRESS_RADIX=HEX;\n")
        mif.write("DATA_RADIX=HEX;\n\n")
        mif.write("CONTENT BEGIN\n")

        for address in range(RAM_WORDS):

            offset = address * 4

            word = int.from_bytes(
                binary[offset:offset + 4],
                byteorder="little"
            )

            mif.write(f"    {address:04X} : {word:08X};\n")

        mif.write("END;\n")

    print(f"Successfully generated {output_file}")
    print(f"Program RAM size: {RAM_BYTES} bytes")
    print(f"Number of 32-bit words: {RAM_WORDS}")


if __name__ == "__main__":

    parser = argparse.ArgumentParser()

    parser.add_argument("input")
    parser.add_argument("output")

    args = parser.parse_args()

    convert_bin_to_mif(args.input, args.output)