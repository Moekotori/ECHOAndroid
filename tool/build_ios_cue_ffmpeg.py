#!/usr/bin/env python3
"""Build the local LGPL audio-only FFmpeg xcframework on macOS before resolving SwiftPM."""
import hashlib
import os
from pathlib import Path
import platform
import runpy
import shutil
import subprocess
import tarfile
import tempfile
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "packages/echo_platform"
PIN = runpy.run_path(str(ROOT / "third_party/echoandroid/scripts/build-ffmpeg.py"))
VERSION = PIN["VERSION"]
VENDOR = PLUGIN / "ios/echo_platform/Vendor"
TARGET = VENDOR / "EchoCueFFmpeg.xcframework"
API = """#pragma once
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
bool EchoCueRender(const char *, const char *, int64_t, int64_t, int32_t, int32_t, bool, int32_t);
#ifdef __cplusplus
}
#endif
"""
BRIDGE = """
#include "EchoCueFFmpeg.h"
#include "CueWaveCore.hpp"
#include <fcntl.h>
#include <sys/stat.h>
extern "C" bool EchoCueRender(const char* src, const char* dst, int64_t start, int64_t end,
                              int32_t before, int32_t after, bool pre, int32_t cd) {
    int in = open(src, O_RDONLY);
    if (in < 0) return false;
    int out = open(dst, O_CREAT | O_EXCL | O_RDWR, 0600);
    struct stat st{};
    bool ok = false;
    if (out >= 0 && fstat(in, &st) == 0) {
        try { ok = echo_cue::render(in, 0, st.st_size, out, start, end, before, after, pre, cd, false); }
        catch (...) {}
    }
    close(in);
    if (out >= 0) { close(out); if (!ok) unlink(dst); }
    return ok;
}
"""


def run(*command, cwd=None):
    subprocess.run([str(x) for x in command], check=True, cwd=cwd)


def build(work, source, sdk, arch):
    base = work / f"{sdk}-{arch}"
    base.mkdir()
    root = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
    triple = f"{arch}-apple-ios15.0" + ("-simulator" if sdk == "iphonesimulator" else "")
    flags = f"-target {triple} -isysroot {root}"
    ffarch = "aarch64" if arch == "arm64" else arch
    run(source / "configure", "--target-os=darwin", f"--arch={ffarch}", "--enable-cross-compile",
        "--cc=clang", f"--extra-cflags={flags}", f"--extra-ldflags={flags}", f"--prefix={base}/out",
        "--disable-asm", "--disable-autodetect", "--disable-everything", "--disable-programs",
        "--disable-doc", "--disable-network", "--disable-gpl", "--disable-nonfree", "--disable-version3",
        "--disable-avdevice", "--disable-avfilter", "--disable-postproc", "--disable-swscale",
        "--disable-shared", "--enable-pic", "--enable-static", "--enable-avformat", "--enable-swresample",
        "--disable-audiotoolbox", "--disable-videotoolbox", "--disable-securetransport",
        "--enable-decoder=tak,ape,flac,tta,wavpack,alac,mp3,aac,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s32le,pcm_f32le",
        "--enable-parser=tak,flac,mpegaudio,aac", "--enable-demuxer=tak,ape,flac,tta,wv,wav,mov,mp3,s16le,s16be",
        cwd=base)
    run("make", "-j", str(min(12, os.cpu_count() or 2)), "install", cwd=base)
    run("clang++", "-target", triple, "-isysroot", root, "-std=c++17", "-I", PLUGIN / "native",
        "-I", work / "headers", "-I", base / "out/include", "-c", work / "cue.cpp", "-o", base / "cue.o")
    output = base / "libEchoCueFFmpeg.a"
    run("xcrun", "libtool", "-static", "-o", output, base / "cue.o", *sorted((base / "out/lib").glob("lib*.a")))
    return output


def main():
    if platform.system() != "Darwin":
        raise SystemExit("Requires macOS with Xcode and the iOS SDK")
    VENDOR.mkdir(parents=True, exist_ok=True)
    cache = ROOT / "build/ios-cue"
    cache.mkdir(parents=True, exist_ok=True)
    archive = cache / f"ffmpeg-{VERSION}.tar.xz"
    if not archive.exists():
        with urlopen(f"https://ffmpeg.org/releases/{archive.name}", timeout=60) as response:
            data = response.read()
            if hashlib.sha256(data).hexdigest() != PIN["SHA256"]:
                raise ValueError("unexpected FFmpeg download")
            archive.write_bytes(data)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != PIN["SHA256"]:
        raise ValueError(f"Bad archive, remove {archive} and retry")
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        work = Path(tmp)
        source = work / f"ffmpeg-{VERSION}"
        with tarfile.open(archive) as files:
            files.extractall(work, filter="data")
        headers = work / "headers"
        headers.mkdir()
        (headers / "EchoCueFFmpeg.h").write_text(API)
        (headers / "module.modulemap").write_text('module EchoCueFFmpeg { header "EchoCueFFmpeg.h" export * }\n')
        (work / "cue.cpp").write_text(BRIDGE)
        device = build(work, source, "iphoneos", "arm64")
        sims = [build(work, source, "iphonesimulator", cpu) for cpu in ("arm64", "x86_64")]
        simulator = work / "libEchoCueFFmpeg.a"
        run("xcrun", "lipo", "-create", *sims, "-output", simulator)
        built = work / TARGET.name
        run("xcodebuild", "-create-xcframework", "-library", device, "-headers", headers,
            "-library", simulator, "-headers", headers, "-output", built)
        shutil.copyfile(source / "COPYING.LGPLv2.1", built / "COPYING.LGPLv2.1")
        previous = work / "previous.xcframework"
        if TARGET.exists():
            TARGET.rename(previous)
        try:
            built.rename(TARGET)
        except Exception:
            if previous.exists():
                previous.rename(TARGET)
            raise
        print(TARGET)


if __name__ == "__main__":
    main()
