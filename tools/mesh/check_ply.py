"""Compare every typed scan attribute and polygon using the independent plyfile reader."""
import pathlib
import sys

import numpy as np
from plyfile import PlyData, PlyElement

original = PlyData.read(sys.argv[1])
directory = pathlib.Path(sys.argv[2])
source = original["vertex"].data
colors = ("red", "green", "blue", "alpha")
data = np.empty(len(source), dtype=source.dtype.descr + [(key, "u1") for key in colors])
for key in source.dtype.names:
    data[key] = source[key]
for j, key in enumerate(colors, start=1):
    data[key] = ((np.arange(len(data)) * j) % 251).astype("u1")

for name, byte_order, text in [("ascii", "=", True), ("little", "<", False), ("big", ">", False)]:
    exported = PlyData.read(directory / ("vellum-" + name + ".ply"))
    assert exported.text == text
    if not text:
        assert exported.byte_order == byte_order
    vertices = exported["vertex"].data
    assert set(vertices.dtype.names) == set(data.dtype.names)
    for key in data.dtype.names:
        actual, expected = vertices[key], data[key]
        assert (actual.dtype.kind, actual.dtype.itemsize) == (expected.dtype.kind, expected.dtype.itemsize)
        np.testing.assert_array_equal(actual, expected, err_msg=key)
    np.testing.assert_equal(len(exported["face"]), len(original["face"]))
    for actual, expected in zip(exported["face"]["vertex_indices"], original["face"]["vertex_indices"]):
        np.testing.assert_array_equal(actual, expected)
    assert exported.comments == original.comments
    assert exported.obj_info == original.obj_info

    reference = PlyData([PlyElement.describe(data, "vertex"), original["face"]],
                        text=text, byte_order=byte_order, comments=original.comments,
                        obj_info=original.obj_info)
    reference.write(directory / ("independent-" + name + ".ply"))
    print(f"{name}: plyfile compared {len(data)} vertices, {len(data.dtype.names)} typed columns, "
          f"{len(original['face'])} polygons and header metadata")
