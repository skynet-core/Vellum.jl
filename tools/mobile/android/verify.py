"""Compare the signed APK's actual JNI library with Julia using Linux ARM64 user-mode QEMU."""

import argparse
import hashlib
from pathlib import Path
import struct
import subprocess
import tempfile
import zipfile

from build import LIBRARY, SOURCE, run, verify_alignment


def check_elf(data):
    if data[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<HH", data, 16) != (3, 183):
        raise ValueError("expected a little-endian AArch64 shared ELF")
    table, = struct.unpack_from("<Q", data, 32)
    stride, count = struct.unpack_from("<HH", data, 54)
    alignments = []
    for i in range(count):
        kind, _, offset, vaddr, _, _, _, align = struct.unpack_from("<IIQQQQQQ", data, table+i*stride)
        if kind == 1:
            if align < 16384 or (offset-vaddr) % align:
                raise ValueError("APK library contains a misaligned PT_LOAD segment")
            alignments.append(align)
    if not alignments:
        raise ValueError("ELF has no loadable segments")
    print("AArch64 ELF PT_LOAD alignments", alignments)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("loader", type=Path, help="a Linux ARM64 ld-linux-aarch64.so.1")
    args = parser.parse_args()
    build = args.build.resolve(strict=True)
    loader = args.loader.resolve(strict=True)
    apk = build / "reading-light-arm64.apk"
    run("apksigner", "verify", apk)
    verify_alignment(apk)
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        with zipfile.ZipFile(apk) as entries:
            lib = entries.read(LIBRARY)
        check_elf(lib)
        (temp / "libvellum_model.so").write_bytes(lib)
        run("clang", "--target=aarch64-linux-gnu", "-fPIE", "-ffreestanding", "-fno-stack-protector",
            "-O2", "-c", SOURCE / "probe.c", "-o", temp / "probe.o")
        run("ld.lld", "-pie", "-e", "_start", "--dynamic-linker", "/lib/ld-linux-aarch64.so.1",
            "-L", temp, "-o", temp / "probe", temp / "probe.o", "-lvellum_model")
        result = run("qemu-aarch64", loader, "--library-path", temp, temp / "probe",
                     stdout=subprocess.PIPE).stdout
    reference = (build / "oracle.bin").read_bytes()
    if len(result) != 555 * 8 or reference != result:
        raise RuntimeError("packaged JNI output differs from the Julia oracle")
    print("555 JNI input pairs matched both Julia results, SHA-256", hashlib.sha256(result).hexdigest())
    run("node", SOURCE / "check_wasm.mjs", build / "reading-light.wasm", build / "oracle.bin")


if __name__ == "__main__":
    main()
