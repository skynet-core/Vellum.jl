"""Compare fixed-time clock compositor frames at their captured pixel coordinates."""
import argparse
import json
import math
from pathlib import Path
import subprocess


def clock_pixels(path, exclude_top):
    width, height = map(int, subprocess.check_output(
        ["magick", "identify", "-format", "%w %h", str(path)]
    ).split())
    if not 0 <= exclude_top < height:
        raise ValueError(f"{path} is too small for the requested clock area")
    pixels = subprocess.check_output([
        "magick", str(path), "-crop", f"{width}x{height-exclude_top}+0+{exclude_top}",
        "+repage", "-alpha", "off", "-colorspace", "sRGB", "-channel", "R",
        "-separate", "+channel", "-depth", "8", "gray:-",
    ])
    if len(pixels) != width * (height - exclude_top):
        raise ValueError(f"Unexpected pixel buffer size for {path}")
    return (width, height), pixels


def compare(reference, candidate):
    # Include the union of visible strokes in the error calculation. A mostly
    # black background otherwise hides differences in their widths and edges.
    active = 0
    squared_error = 0
    reference_light = 0
    candidate_light = 0
    thresholds = (16, 64, 128)
    intersections = [0] * len(thresholds)
    unions = [0] * len(thresholds)
    for a, b in zip(reference, candidate, strict=True):
        peak = max(a, b)
        if peak < 8:
            continue
        active += 1
        squared_error += (a - b) ** 2
        reference_light += a
        candidate_light += b
        for i, level in enumerate(thresholds):
            if peak >= level:
                unions[i] += 1
                intersections[i] += min(a, b) >= level
    if not active or not reference_light:
        raise ValueError("The reference region contains no visible clock strokes")
    return {
        "active_pixels": active,
        "active_rmse_out_of_255": round(math.sqrt(squared_error / active), 3),
        "candidate_to_reference_brightness": round(candidate_light / reference_light, 4),
        "stroke_intersection_over_union": {
            level: round(overlap / total, 4) if total else None
            for level, overlap, total in zip(thresholds, intersections, unions)
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--renderers", nargs="+", default=["canvas", "webgl2", "webgpu"])
    parser.add_argument("--exclude-top", type=int, default=64,
                        help="physical pixels occupied by toolbar and folded settings")
    options = parser.parse_args()
    results = []
    for scene in ("default", "depth13"):
        size, reference = clock_pixels(options.reference / f"egui-{scene}.png", options.exclude_top)
        for renderer in options.renderers:
            actual, candidate = clock_pixels(options.candidate / f"{renderer}-{scene}.png", options.exclude_top)
            if size != actual:
                raise ValueError(f"Mismatched frame sizes {size} and {actual}")
            results.append(dict(scene=scene, renderer=renderer, dimensions=size,
                                excluded_top=options.exclude_top, **compare(reference, candidate)))
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
