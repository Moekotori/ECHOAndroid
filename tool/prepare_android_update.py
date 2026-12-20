"""Prepare both APKs and update.json for a Moekotori/echoandroid GitHub Release."""

import argparse
from datetime import date
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from urllib.request import urlopen
from zipfile import ZipFile


RELEASES = "https://github.com/moekotori/echoandroid/releases"
# Certificate of the existing public ECHOAndroid APK, shared by both clients.
SIGNER = "a55e71620fd78ef38b556d675f0f8ac081185b5a00d5e91caf7b8b2126369b42"
ROOT = Path(__file__).resolve().parents[1]


def inspect_apk(apk, build_tools, *, arm64_only):
    suffix = ".bat" if os.name == "nt" else ""
    certificates = subprocess.check_output(
        [build_tools / f"apksigner{suffix}", "verify", "--print-certs", apk],
        encoding="utf-8", errors="replace",
    )
    digests = re.findall(r"certificate SHA-256 digest: ([0-9a-fA-F]+)", certificates)
    if {digest.lower() for digest in digests} != {SIGNER}:
        raise ValueError("APK must use the existing ECHOAndroid release signing certificate")

    aapt = build_tools / ("aapt.exe" if os.name == "nt" else "aapt")
    badging = subprocess.check_output([aapt, "dump", "badging", apk]).decode("utf-8")
    package = re.search(
        r"^package: name='app\.echo\.android' versionCode='(?P<code>\d+)' "
        r"versionName='(?P<name>(?P<date>\d{2}\.\d{1,2}\.\d{1,2})(?:b(?P<suffix>[1-9]\d?))?)'",
        badging, re.MULTILINE,
    )
    if not package:
        raise ValueError("Expected app.echo.android with a YY.M.D or YY.M.DbN version")
    code, name = int(package["code"]), package["name"]
    year, month, day = map(int, package["date"].split("."))
    shipped = date(2000 + year, month, day)
    revision = int(package["suffix"] or "0") + 1
    expected_code = int(shipped.strftime("%y%m%d")) * 100 + revision
    if revision > 99 or code != expected_code:
        raise ValueError("Expected YYMMDD * 100 + release revision (1–99) matching the version name")
    with ZipFile(apk) as archive:
        if arm64_only and any(n.startswith("lib/") and n.endswith(".so")
                              and not n.startswith("lib/arm64-v8a/") for n in archive.namelist()):
            raise ValueError("Expected an ARM64-only APK")
        for abi in ("arm64-v8a",) if arm64_only else ("armeabi-v7a", "arm64-v8a"):
            archive.getinfo(f"lib/{abi}/libflutter.so")
            archive.getinfo(f"lib/{abi}/libapp.so")
    return code, name


def checksum(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def prepare(apk, arm64_apk, build_tools, output):
    code, name = inspect_apk(apk, build_tools, arm64_only=False)
    if inspect_apk(arm64_apk, build_tools, arm64_only=True) != (code, name):
        raise ValueError("Both APKs must have the same version")

    with urlopen(f"{RELEASES}/latest/download/update.json", timeout=15) as response:
        current = json.load(response)
    if code <= current["versionCode"]:
        raise ValueError(f"APK must be newer than published versionCode {current['versionCode']}")

    tag = f"v{name}"
    filename = f"ECHOAndroid-{name}-release.apk"
    arm_name = f"ECHOAndroid-{name}-arm64-v8a-release.apk"
    output.mkdir(parents=True, exist_ok=True)
    destination = output / tag
    # Stage all assets together so an interrupted copy cannot leave a partial release.
    with tempfile.TemporaryDirectory(dir=output) as temp:
        staging = Path(temp) / tag
        staging.mkdir()
        def stage(source, asset_name):
            target = staging / asset_name
            shutil.copyfile(source, target)
            return dict(apkUrl=f"{RELEASES}/download/{tag}/{asset_name}",
                        size=target.stat().st_size, sha256=checksum(target))

        manifest = dict(schemaVersion=1, versionCode=code, versionName=name,
                        **stage(apk, filename))
        manifest["arm64-v8a"] = stage(arm64_apk, arm_name)
        (staging / "update.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        if destination.exists():
            if all((destination / f.name).is_file() and checksum(destination / f.name) == checksum(f)
                   for f in staging.iterdir()):
                return destination
            raise ValueError(f"Different assets already exist at {destination}")
        staging.rename(destination)
    return destination


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", type=Path, default=ROOT / "build/app/outputs/flutter-apk/app-release.apk")
    parser.add_argument("--arm64-apk", type=Path, default=ROOT / "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk")
    parser.add_argument("--build-tools", type=Path, required=True, help="Android SDK build-tools version directory")
    parser.add_argument("--output", type=Path, default=ROOT / "build/github-release")
    args = parser.parse_args()
    print(prepare(args.apk, args.arm64_apk, args.build_tools, args.output))
