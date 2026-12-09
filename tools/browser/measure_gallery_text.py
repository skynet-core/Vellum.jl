"""Compare actual Gallery text pixels from the appearance mode of egui_reference.mjs."""
import argparse
import csv
import json
import statistics
import subprocess
from pathlib import Path

LABELS = ("Label", "Hyperlink", "TextEdit", "Button", "Link", "Checkbox",
          "RadioButton", "SelectableLabel", "ComboBox")


def label_masks(image, reference, density):
    # Sample only the blue label column. Locate its first row and follow
    # the 24-point layout. The adjacent values and window title are excluded.
    x, y, width = (760, 106, 141) if reference else (698, 100, 134)
    width *= density
    height = 240 * density
    region = f"{width}x{height}+{x*density}+{y*density}"
    pixels = subprocess.check_output(["magick", str(image), "-crop", region, "+repage",
                                      "-alpha", "off", "-depth", "8", "RGB:-"])
    if len(pixels) != 3 * width * height:
        raise ValueError(f"Unexpected capture extent for {image}")
    ink = [max(0, blue - red) for red, blue in zip(pixels[::3], pixels[2::3])]
    first = next(row for row in range(34 * density)
                 if sum(v > 55 for v in ink[row*width+1:(row+1)*width]) >= 3*density)
    masks = []
    for index, label in enumerate(LABELS):
        center = first + (24*index + 5)*density
        marks = {}
        for row in range(max(0, center-10*density), center+10*density):
            for col, value in enumerate(ink[row*width:(row+1)*width]):
                if value >= 14:
                    marks[col, row] = value
        if len(marks) < 10:
            raise ValueError(f"Could not find {label} in {image}")
        peak = statistics.quantiles(marks.values(), n=20)[-1]
        core = [point for point, value in marks.items() if value >= max(20, .1*peak)]
        xs, ys = zip(*core)
        left, top = min(xs), min(ys)
        mask = {(px-left, py-top): min(1, value/peak) for (px, py), value in marks.items()}
        masks.append((max(xs)-left+1, max(ys)-top+1, mask))
    return masks


def aligned_overlap(reference, actual, density):
    total = sum(reference.values()) + sum(actual.values())
    shared = max(sum(min(value, actual.get((x+dx, y+dy), 0))
                     for (x, y), value in reference.items())
                 for dx in range(-2*density, 2*density+1)
                 for dy in range(-2*density, 2*density+1))
    return shared / (total - shared)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="capture directory containing appearance.json")
    directory = parser.parse_args().directory
    cases = json.loads((directory / "appearance.json").read_text())["cases"]
    with (directory / "gallery-text.tsv").open("w", newline="") as output:
        table = csv.writer(output, delimiter="\t", lineterminator="\n")
        table.writerow(("theme", "dpr", "renderer", "label", "ref_width", "width",
                        "ref_height", "height", "aligned_ink_overlap"))
        for case in cases:
            density = case["metadata"]["devicePixelRatio"]
            theme = case["metadata"]["preferredTheme"]
            prefix = case["name"]
            reference = label_masks(directory / f"{prefix}-egui.png", True, density)
            for renderer in case["checks"]:
                current = label_masks(directory / f"{prefix}-{renderer}.png", False, density)
                for name, (rw, rh, ref), (w, h, mask) in zip(LABELS, reference, current):
                    table.writerow((theme, density, renderer, name, rw, w, rh, h,
                                    round(aligned_overlap(ref, mask, density), 4)))


if __name__ == "__main__":
    main()
