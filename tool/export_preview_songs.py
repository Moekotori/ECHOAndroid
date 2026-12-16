"""把 ECHO PC 曲库里的一组真实曲目导出给网页样例：元数据、歌词和封面。

    python tool/export_preview_songs.py [--count 12] [--track-id 141 --track-id 16620] [--out web/preview-songs]

结果写到 web/preview-songs/（已在 .gitignore），`flutter run -d chrome` 与 `flutter build web`
都会带上；Android 包不含这个目录。样例模式启动时读 songs.json，读不到就用自拟样例歌词。

歌词来源依次为 PC 的歌词覆盖（library.lyrics-overrides，常带逐字、翻译、罗马音）和
音频旁的同名 .lrc。默认挑带歌词、听得多的曲目，跳过练习包、合集和纯音乐，每位艺人最多两首。
只读 PC 数据库，不改动 PC 端任何文件。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import re
import shutil
import sqlite3
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PC_DATA = Path(os.environ.get("LOCALAPPDATA", "")) / "ECHO GPUI"
JUNK_ALBUM = re.compile(r"pack|practice|compilation", re.I)
JUNK_ARTIST = {"va", "various artist", "various artists", "unknown artist", ""}
COVER_NAMES = ("cover", "folder", "front", "albumart", "album")
IMAGE_EXT = (".jpg", ".jpeg", ".png", ".webp")


def plain_path(path: str) -> str:
    return path[4:] if path.startswith("\\\\?\\") else path


def override_lines(overrides: Path, path: str) -> list[dict] | None:
    """PC 按 sha256("file\\0" + 路径) 命名覆盖文件，见 echo-library lyrics/overrides.rs。"""
    for candidate in (path, plain_path(path)):
        digest = hashlib.sha256(b"file\0" + candidate.encode("utf-8", "surrogatepass")).hexdigest()
        file = overrides / f"{digest}.json"
        if not file.is_file():
            continue
        try:
            value = json.loads(file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return None
        if isinstance(value, dict) and isinstance(value.get("Network"), list):
            return value["Network"]
        return None  # "Instrumental" 等标记
    return None


def read_lrc(path: str) -> str | None:
    file = Path(plain_path(path)).with_suffix(".lrc")
    if not file.is_file() or file.stat().st_size > 2 * 1024 * 1024:
        return None
    raw = file.read_bytes()
    for encoding in ("utf-8-sig", "gb18030", "shift_jis", "utf-16"):
        try:
            return raw.decode(encoding)
        except UnicodeDecodeError:
            continue
    return None


def clean_lines(lines: list[dict]) -> list[dict]:
    """去掉 None 字段，保持 Echo Link 歌词响应的形状。"""

    def strip(value):
        if isinstance(value, dict):
            return {k: strip(v) for k, v in value.items() if v is not None and v != []}
        if isinstance(value, list):
            return [strip(v) for v in value]
        return value

    return [strip(line) for line in lines if line.get("timeMs") is not None]


def find_cover(audio: Path, out: Path) -> bool:
    """先取内嵌封面，再找同目录的封面图；缩到 600 px 以内的 JPEG。"""
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        return False

    def convert(source: Path, extra: list[str]) -> bool:
        result = subprocess.run(
            [ffmpeg, "-v", "error", "-y", *extra, "-i", str(source), "-an", "-frames:v", "1",
             "-vf", "scale='min(600,iw)':-2", "-q:v", "4", str(out)],
            capture_output=True,
        )
        return result.returncode == 0 and out.is_file() and out.stat().st_size > 0

    if convert(audio, []):
        return True
    images = [p for p in audio.parent.iterdir() if p.suffix.lower() in IMAGE_EXT]
    images.sort(key=lambda p: (p.stem.lower() not in COVER_NAMES, -p.stat().st_size))
    return bool(images) and convert(images[0], [])


def lyric_score(lines: list[dict] | None, lrc: str | None, duration: float = 0) -> float:
    """歌词越丰富分越高；歌词比音频长（剪辑版配了完整版歌词）时为 0，时间对不上。"""
    limit = (duration + 5) * 1000 if duration > 0 else None
    if lines:
        timed = [l for l in lines if l.get("timeMs") is not None]
        if len(timed) < 10:
            return 0
        if limit and max(l["timeMs"] for l in timed) > limit:
            return 0
        words = sum(1 for l in timed if l.get("words")) / len(timed)
        translated = sum(1 for l in timed if l.get("translation")) / len(timed)
        roman = sum(1 for l in timed if l.get("romanization")) / len(timed)
        return 2 + words * 3 + translated * 2 + roman
    if lrc:
        stamps = [int(m) * 60000 + float(sec) * 1000
                  for m, sec in re.findall(r"^\[(\d+):(\d+(?:\.\d+)?)\]", lrc, re.M)]
        if limit and stamps and max(stamps) > limit:
            return 0
        return 1 if len(stamps) >= 10 else 0
    return 0


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data", type=Path, default=PC_DATA, help="ECHO PC 数据目录")
    parser.add_argument("--out", type=Path, default=ROOT / "web" / "preview-songs")
    parser.add_argument("--count", type=int, default=12)
    parser.add_argument("--track-id", type=int, action="append", default=[], help="指定 PC 曲目 ID，排在最前")
    args = parser.parse_args()

    database = args.data / "library.sqlite"
    overrides = args.data / "library.lyrics-overrides"
    if not database.is_file():
        print(f"找不到 PC 曲库：{database}", file=sys.stderr)
        return 1
    db = sqlite3.connect(f"file:{database.as_posix()}?mode=ro&immutable=1", uri=True)
    rows = db.execute(
        """select t.id, t.path, t.title, t.artist, t.album, t.album_artist, t.duration, t.codec,
                  t.sample_rate, t.bit_depth, t.bitrate, t.track_no, t.disc_no,
                  (select count(*) from listening_history h where h.path = t.path) as plays,
                  exists(select 1 from liked_tracks l where l.track_id = t.id) as liked
           from tracks t
           where t.path not like 'remote:%'"""
    ).fetchall()

    # osu!、Geometry Dash 等游戏目录里多是剪辑版和谱面背景，只占三分之一。
    game_roots = [
        plain_path(path).lower().rstrip("\\") + "\\"
        for (path,) in db.execute(
            "select path from catalog_folders where scan_profile in ('osu', 'geometry-dash')"
        )
    ]

    def is_game(path: str) -> bool:
        lower = plain_path(path).lower()
        return any(lower.startswith(root) for root in game_roots)

    forced = {tid: i for i, tid in enumerate(args.track_id)}
    candidates = []
    for row in rows:
        tid, path, title, artist, album, *_rest = row
        plays, liked = row[13], row[14]
        is_forced = tid in forced
        if not is_forced and (
            JUNK_ALBUM.search(album) or artist.strip().lower() in JUNK_ARTIST or row[6] < 60
        ):
            continue
        lines = override_lines(overrides, path) if overrides.is_dir() else None
        lrc = None if lines else read_lrc(path)
        score = lyric_score(lines, lrc, row[6])
        if score == 0 and not is_forced:
            continue
        game = is_game(path)
        rank = (0, forced[tid]) if is_forced else (1, -(score + math.log1p(plays) * 0.6 + liked + (0 if game else 3)))
        candidates.append((rank, row, lines, lrc, game))
    candidates.sort(key=lambda c: c[0])

    picked, per_artist, games = [], {}, 0
    for rank, row, lines, lrc, game in candidates:
        artist = row[3]
        if rank[0] == 1 and (per_artist.get(artist, 0) >= 2 or (game and games >= args.count // 3)):
            continue
        per_artist[artist] = per_artist.get(artist, 0) + 1
        games += game
        picked.append((rank[0], -lyric_score(lines, lrc, row[6]), row, lines, lrc))
        if len(picked) >= max(args.count, len(forced)):
            break

    if args.out.exists():
        shutil.rmtree(args.out)
    (args.out / "covers").mkdir(parents=True)
    songs = []
    # 指定的曲目在前，其余按歌词丰富程度排，样例播放页打开的第一首有逐字和翻译。
    picked = [p[2:] for p in sorted(picked, key=lambda p: p[:2])]
    for row, lines, lrc in picked:
        tid, path, title, artist, album, album_artist, duration, codec, rate, depth, bitrate, track_no, disc_no, plays, liked = row
        cover = args.out / "covers" / f"{tid}.jpg"
        has_cover = find_cover(Path(plain_path(path)), cover)
        if lines:
            lyrics = {"kind": "synced", "offsetMs": 0, "lines": clean_lines(lines)}
        elif lrc:
            lyrics = {"kind": "lrc", "text": lrc}
        else:
            lyrics = None
        songs.append({
            "id": tid,
            "title": title,
            "artist": artist,
            "album": album,
            "albumArtist": album_artist,
            "durationMs": round(duration * 1000),
            "codec": codec,
            "sampleRate": rate,
            "bitDepth": depth,
            "bitrate": bitrate,
            "trackNo": track_no or None,
            "discNo": disc_no or None,
            "plays": plays,
            "liked": bool(liked),
            "cover": f"covers/{tid}.jpg" if has_cover else None,
            "lyrics": lyrics,
        })
        kind = lyrics["kind"] if lyrics else "none"
        print(f"{tid:>6}  {kind:<6} {'cover' if has_cover else '     '}  {title} — {artist}")

    (args.out / "songs.json").write_text(
        json.dumps({"source": "ECHO PC", "songs": songs}, ensure_ascii=False), encoding="utf-8"
    )
    print(f"已写入 {len(songs)} 首到 {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
