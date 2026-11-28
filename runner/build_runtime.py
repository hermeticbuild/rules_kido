#!/usr/bin/env python3
"""Build the release runtime archives with pinned upstream Kido and Go."""

import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
from urllib.request import urlopen


GO_VERSION = "go1.26.3"
KIDO_VERSION = "0.6.0"
KIDO_COMMIT = "737ca58f5c9df2cfbff96735f767528244cd9cb1"
KIDO_URL = f"https://codeload.github.com/kido-sh/kido/tar.gz/{KIDO_COMMIT}"
KIDO_SHA256 = "01e9b230114148309a62d7c1de22ea58208b825ddfd7ee8a1d46bf8c6bc20780"
RUNNER = Path(__file__).resolve().parent
KIDO_PATCHES = (
    RUNNER / "kido-tcg-clock.patch",
    RUNNER / "kido-copy-back.patch",
    RUNNER / "kido-reported-capacity.patch",
    RUNNER / "kido-disk-scan.patch",
)


def go_environment():
    env = os.environ.copy()
    for key in ("GOROOT", "GOOS", "GOARCH", "GOEXPERIMENT"):
        env.pop(key, None)
    env.update(
        CGO_ENABLED="0",
        GOAMD64="v1",
        GOARM64="v8.0",
        GOENV="off",
        GOFLAGS="",
        GONOPROXY="",
        GONOSUMDB="",
        GOPRIVATE="",
        GOPROXY="https://proxy.golang.org",
        GOSUMDB="sum.golang.org",
        GOTOOLCHAIN=GO_VERSION,
        GOWORK="off",
    )
    return env


def fetch_kido(work):
    archive = work / "kido.tar.gz"
    with urlopen(KIDO_URL, timeout=60) as response, archive.open("wb") as dest:
        shutil.copyfileobj(response, dest)
    if sha256(archive) != KIDO_SHA256:
        raise RuntimeError("Kido source checksum mismatch")
    with tarfile.open(archive, "r:gz") as tar:
        tar.extractall(work, filter="data")
    source = work / f"kido-{KIDO_COMMIT}"
    for patch in KIDO_PATCHES:
        subprocess.run(["git", "apply", "--whitespace=error", str(patch)], cwd=source, check=True)
    return source


def sha256(file):
    with file.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def license_files(root, archive_prefix):
    return {
        f"{archive_prefix}/{file.relative_to(root)}": file.read_bytes()
        for pattern in ("LICENSE*", "COPYING*", "NOTICE*", "PATENTS*")
        for file in root.rglob(pattern)
        if file.is_file()
    }


def notices(kido, env):
    goroot = Path(subprocess.check_output(["go", "env", "GOROOT"], env=env, text=True).strip())
    files = {
        "licenses/rules_kido/LICENSE": (RUNNER.parent / "LICENSE").read_bytes(),
        "licenses/go/LICENSE": (goroot / "LICENSE").read_bytes(),
        "licenses/go/PATENTS": (goroot / "PATENTS").read_bytes(),
        "licenses/kido/go.mod": (kido / "go.mod").read_bytes(),
        "licenses/kido/go.sum": (kido / "go.sum").read_bytes(),
        "SOURCE.txt": (
            "rules_kido runner source is in the source archive for this release.\n"
            f"Kido {KIDO_VERSION} source: {KIDO_URL}\n"
            f"Kido source SHA-256: {KIDO_SHA256}\n"
            "Kido source changes are in sources/*.patch.\n"
            f"Go source: https://go.dev/dl/{GO_VERSION}.src.tar.gz\n"
            "Kido module versions and checksums are in licenses/kido/go.mod and go.sum.\n"
        ).encode(),
    }
    files.update({f"sources/{patch.name}": patch.read_bytes() for patch in KIDO_PATCHES})
    files.update(license_files(kido, "licenses/kido"))
    files.update(license_files(goroot / "src/vendor", "licenses/go/vendor"))
    output = subprocess.check_output(["go", "mod", "download", "-json"], cwd=kido, env=env, text=True)
    decoder = json.JSONDecoder()
    while output.strip():
        module, end = decoder.raw_decode(output.lstrip())
        output = output.lstrip()[end:]
        files.update(license_files(Path(module["Dir"]), f"licenses/{module['Path']}"))
    return files


def pack(file, members):
    with file.open("wb") as dest, gzip.GzipFile(filename="", mode="wb", fileobj=dest, mtime=0) as zipped:
        with tarfile.open(fileobj=zipped, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            for name in sorted(members):
                contents = members[name]
                hdr = tarfile.TarInfo(name)
                hdr.mode = 0o644 if "/" in name or name == "SOURCE.txt" else 0o755
                hdr.size = len(contents)
                tar.addfile(hdr, io.BytesIO(contents))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Directory for runtime tarballs and SHA256SUMS")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)

    env = go_environment()
    sums = []
    with tempfile.TemporaryDirectory(prefix="kido-release-") as temp:
        work = Path(temp)
        kido = fetch_kido(work)
        metadata = notices(kido, env)
        for arch in ("amd64", "arm64"):
            target_env = dict(env, GOOS="linux", GOARCH=arch)
            files = dict(metadata)
            for name, cwd, package, ldflags in (
                ("kido", kido, "./cmd/kido", f"-X main.version={KIDO_VERSION}"),
                ("kido-runner", RUNNER, ".", ""),
            ):
                binary = work / name
                subprocess.run(
                    ["go", "build", "-trimpath", "-buildvcs=false", "-mod=readonly",
                     f"-ldflags=-s -w -buildid= {ldflags}", "-o", str(binary), package],
                    cwd=cwd, env=target_env, check=True,
                )
                files[name] = binary.read_bytes()
            archive = args.output / f"kido-runtime-linux-{arch}.tar.gz"
            pack(archive, files)
            sums.append(f"{sha256(archive)}  {archive.name}\n")
    (args.output / "SHA256SUMS").write_text("".join(sums), encoding="utf-8")
    print("".join(sums), end="")


if __name__ == "__main__":
    main()
