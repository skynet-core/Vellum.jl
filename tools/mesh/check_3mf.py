"""Strict lib3mf reader/writer qualification for single-model 3MF files.

Usage: PYTHONPATH=/path/to/lib3mf python tools/mesh/check_3mf.py rewrite INPUT OUTPUT
       PYTHONPATH=/path/to/lib3mf python tools/mesh/check_3mf.py compare INPUT OUTPUT
       PYTHONPATH=/path/to/lib3mf JULIA_PROJECT=/path/to/project python tools/mesh/check_3mf.py roundtrip INPUT...
The optional lib3mf 2.5.0 Python distribution supplies its own native library.
"""
import sys
import subprocess
import tempfile
from pathlib import Path
import lib3mf


def items(iterator):
    while iterator.MoveNext():
        yield iterator.GetCurrent()


def load(path):
    model = lib3mf.get_wrapper().CreateModel()
    reader = model.QueryReader("3mf")
    reader.SetStrictModeActive(True)
    reader.ReadFromFile(path)
    warnings = [reader.GetWarning(i) for i in range(reader.GetWarningCount())]
    if warnings:
        raise AssertionError(f"strict reader warnings in {path}: {warnings}")
    return model


def matrix(value):
    return tuple(tuple(row) for row in value.Fields)


def signature(model):
    objects = []
    for obj in items(model.GetObjects()):
        if isinstance(obj, lib3mf.MeshObject):
            geometry = (tuple(tuple(v.Coordinates) for v in obj.GetVertices()),
                        tuple(tuple(obj.GetTriangle(i).Indices) for i in range(obj.GetTriangleCount())))
            components = ()
        elif isinstance(obj, lib3mf.ComponentsObject):
            geometry = ()
            components = tuple((obj.GetComponent(i).GetObjectResourceID(), obj.GetComponent(i).GetUUID(),
                                matrix(obj.GetComponent(i).GetTransform()))
                               for i in range(obj.GetComponentCount()))
        else:
            raise AssertionError(f"unexpected object type: {type(obj)}")
        objects.append((obj.GetResourceID(),obj.GetUUID(),obj.GetType(),geometry,components))
    build = tuple((item.GetObjectResourceID(),item.GetUUID(),matrix(item.GetObjectTransform()))
                  for item in items(model.GetBuildItems()))
    return model.GetUnit(),model.GetBuildUUID(),tuple(objects),build


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("rewrite","compare","roundtrip"):
        raise SystemExit(__doc__)
    mode = sys.argv[1]
    if mode == "roundtrip":
        # The caller selects a Julia project containing the optional reader/writer dependencies.
        expression = "using VellumMeshIO, EzXML, ZipArchives; writemesh(ARGS[2],readmesh(ARGS[1]))"
        julia = __import__("os").environ.get("JULIA", "julia")
        for source in sys.argv[2:]:
            with tempfile.TemporaryDirectory(prefix="vellum-lib3mf-") as directory:
                rewritten = str(Path(directory)/"lib3mf.3mf")
                final = str(Path(directory)/"vellum.3mf")
                original = load(source)
                writer = original.QueryWriter("3mf")
                writer.WriteToFile(rewritten)
                warnings = [writer.GetWarning(i) for i in range(writer.GetWarningCount())]
                if warnings:
                    raise AssertionError(f"writer warnings: {warnings}")
                before = load(rewritten)
                subprocess.run([julia,"--startup-file=no","-e",expression,rewritten,final],check=True)
                assert signature(before) == signature(load(final)), "UUIDs or core geometry changed"
                print(f"strict lib3mf writer → Vellum → strict reader passed: {source}")
        return
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    source,destination = sys.argv[2:]
    original = load(source)
    if mode == "rewrite":
        writer = original.QueryWriter("3mf")
        writer.WriteToFile(destination)
        warnings = [writer.GetWarning(i) for i in range(writer.GetWarningCount())]
        if warnings:
            raise AssertionError(f"writer warnings: {warnings}")
    converted = load(destination)
    if mode == "compare":
        assert signature(original) == signature(converted), "UUIDs or core geometry changed"
    print(f"strict lib3mf {mode} passed: {source} -> {destination}")


if __name__ == "__main__":
    main()
