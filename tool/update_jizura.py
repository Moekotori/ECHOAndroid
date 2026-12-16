"""从 JIZURA 源码重建「字面」歌词样式用的引擎：third_party/jizura/jizura.js。

    python tool/update_jizura.py [JIZURA 检出目录]

不给目录时浅克隆 COMMIT 指定的版本到临时目录。引擎是 JIZURA 的 src/*.js 按文件名顺序拼接
（与上游 build.py 相同），去掉编辑器界面 12_ui.js，再应用 ECHO 的本地补丁；MP4 封装库不随附。改 COMMIT 后重跑，
再在播放页「字面」样式里看几首歌，确认宿主页 assets/jizura/host.html 用到的接口仍在。
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = "https://github.com/852wa/JIZURA.git"
COMMIT = "4c8278cef161b38b132055e7b5efa112a5d41790"
ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "third_party" / "jizura"
SKIP = {"12_ui.js"}


def checkout() -> Path:
    tmp = Path(tempfile.mkdtemp(prefix="jizura-"))
    subprocess.run(["git", "init", "-q", str(tmp)], check=True)
    subprocess.run(["git", "-C", str(tmp), "fetch", "-q", "--depth", "1", REPO, COMMIT], check=True)
    subprocess.run(["git", "-C", str(tmp), "checkout", "-q", "FETCH_HEAD"], check=True)
    return tmp


def main() -> None:
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else checkout()
    version = (src / "VERSION").read_text(encoding="utf-8").strip()
    files = [f for f in sorted((src / "src").glob("*.js")) if f.name not in SKIP]
    body = "\n".join(f.read_text(encoding="utf-8") for f in files).replace("@VERSION@", version)
    head = (
        f"/*! JIZURA 字面 v{version} engine | MIT License | (c) 2026 hakoniwa\n"
        f" * {REPO.removesuffix('.git')} @ {COMMIT}\n"
        " * Built by tool/update_jizura.py: src/*.js without the editor UI. */\n"
    )
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="jizura-build-") as tmp:
        bundle = Path(tmp) / "jizura.js"
        bundle.write_text(head + body, encoding="utf-8", newline="\n")
        for patch in sorted((OUT / "patches").glob("*.patch")):
            subprocess.run(["git", "apply", str(patch)], cwd=tmp, check=True)
        shutil.copyfile(bundle, OUT / bundle.name)
    shutil.copy(src / "LICENSE", OUT / "LICENSE")
    print(f"{OUT / 'jizura.js'}: v{version}, {len(files)} files, {(OUT / 'jizura.js').stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
