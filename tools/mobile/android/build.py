"""Build a test-signed native ARM64 APK using the installed toolchain, then verify it."""

import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zipfile


SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parents[2]
LIBRARY = "lib/arm64-v8a/libvellum_model.so"


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def assemble(manifest, dex, library, unsigned):
    """Store native code at a 16 KiB boundary and the resource table at a 4-byte boundary."""
    with zipfile.ZipFile(manifest) as base, zipfile.ZipFile(unsigned, "w") as apk:
        apk.writestr("AndroidManifest.xml", base.read("AndroidManifest.xml"), zipfile.ZIP_DEFLATED)
        apk.write(dex, "classes.dex", zipfile.ZIP_DEFLATED)
        for name, data, alignment in (("resources.arsc", base.read("resources.arsc"), 4),
                                      (LIBRARY, library.read_bytes(), 16384)):
            info = zipfile.ZipInfo(name)
            offset = apk.fp.tell() + 30 + len(name.encode())
            padding = -offset % alignment
            if 0 < padding < 4:
                padding += alignment
            if padding:
                info.extra = struct.pack("<HH", 0xCAFE, padding - 4) + bytes(padding - 4)
            apk.writestr(info, data, zipfile.ZIP_STORED)


def verify_alignment(apk):
    """Check local ZIP headers after signing. The central-directory extra fields can differ."""
    with apk.open("rb") as stream, zipfile.ZipFile(apk) as entries:
        for name, alignment in (("resources.arsc", 4), (LIBRARY, 16384)):
            entry = entries.getinfo(name)
            stream.seek(entry.header_offset + 26)
            lengths = struct.unpack("<HH", stream.read(4))
            offset = entry.header_offset + 30 + sum(lengths)
            if entry.compress_type != zipfile.ZIP_STORED or offset % alignment:
                raise RuntimeError(f"{name} must be stored and aligned to {alignment} bytes")
            print(f"{name} stored at byte {offset}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("android_jar", type=Path, help="Android platform android.jar")
    parser.add_argument("output", type=Path, help="new or empty build directory")
    args = parser.parse_args()
    platform = args.android_jar.resolve(strict=True)
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    if any(out.iterdir()):
        parser.error("choose a new or empty output directory")
    for tool in ("julia", "javac", "d8", "aapt2", "apksigner", "clang", "ld.lld", "openssl"):
        if shutil.which(tool) is None:
            parser.error(f"add {tool} to PATH")
    classes = out / "classes"
    dex = out / "dex"
    classes.mkdir()
    dex.mkdir()
    run("julia", "--startup-file=no", f"--project={ROOT}", SOURCE / "model.jl", out)
    objects = []
    for name, source in (("adjust", out / "adjust.ll"), ("argb", out / "argb.ll"),
                         ("jni", SOURCE / "android_jni.c")):
        obj = out / (name + ".o")
        run("clang", "--target=aarch64-linux-android24", "-fPIC", "-ffreestanding", "-O2",
            "-c", source, "-o", obj)
        objects.append(obj)
    library = out / "libvellum_model.so"
    run("ld.lld", "-shared", "-soname", library.name, "-z", "now", "-z", "relro",
        "-z", "noexecstack", "-z", "max-page-size=16384", "-z", "common-page-size=16384",
        "--no-undefined", "--build-id=sha1", "-o", library, *objects)
    run("javac", "--release", "8", "-g:none", "-cp", platform, "-d", classes, SOURCE / "ReadingLight.java")
    run("d8", "--release", "--min-api", "24", "--lib", platform, "--output", dex,
        *sorted(classes.rglob("*.class")))
    manifest = out / "manifest.apk"
    run("aapt2", "link", "-I", platform, "--manifest", SOURCE / "AndroidManifest.xml", "-o", manifest)
    unsigned = out / "unsigned.apk"
    apk = out / "reading-light-arm64.apk"
    assemble(manifest, dex / "classes.dex", library, unsigned)
    with tempfile.TemporaryDirectory() as keys:
        # Every build gets a temporary certificate. Never look up a user keystore.
        pem, pk8, cert = (Path(keys) / name for name in ("key.pem", "key.pk8", "cert.pem"))
        run("openssl", "req", "-new", "-x509", "-newkey", "rsa:3072", "-nodes", "-days", "30",
            "-subj", "/CN=Disposable Vellum fixture/", "-keyout", pem, "-out", cert,
            stderr=subprocess.DEVNULL)
        run("openssl", "pkcs8", "-topk8", "-nocrypt", "-outform", "DER", "-in", pem, "-out", pk8)
        run("apksigner", "sign", "--key", pk8, "--cert", cert,
            "--v1-signing-enabled", "false", "--v2-signing-enabled", "true",
            "--v3-signing-enabled", "true", "--v4-signing-enabled", "false",
            "--out", apk, unsigned)
    run("apksigner", "verify", "--verbose", apk)
    run("aapt2", "dump", "badging", apk)
    verify_alignment(apk)
    print(apk)


if __name__ == "__main__":
    main()
