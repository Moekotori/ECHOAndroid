"""Run the Android remote bar against an isolated ECHO Server. Never use a personal library."""

import argparse
import json
import os
import queue
import re
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import wave
from pathlib import Path

APP = "app.echo.android.dev"


def lines(process):
    received = queue.Queue()

    def read():
        for line in process.stdout:
            received.put(line.strip())
        received.put(None)

    threading.Thread(target=read, daemon=True).start()
    return received


def launch(args, **kwargs):
    return subprocess.Popen(
        [str(arg) for arg in args],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        **kwargs,
    )


class Console:
    def __init__(self, pc, root):
        music = root / "audio"
        music.mkdir()
        for index, letter in enumerate("ABC"):
            with wave.open(str(music / f"EchoQA1226{letter}.wav"), "wb") as audio:
                audio.setparams((2, 2, 44100, 0, "NONE", "PCM"))
                # Different lengths avoid duplicate-file grouping.
                audio.writeframes(bytes((45 + index) * 44100 * 4))
        env = os.environ.copy()
        for key in ("ECHO_LIBRARY_DB", "ECHO_GPUI_DB"):
            env.pop(key, None)
        env["ECHO_GPUI_PROFILE_ROOT"] = str(root / "profile")
        env["ECHO_AUDIO_HOST"] = str(pc / "target/audio-host/bin/echo-audio-host.exe")
        self.process = launch(
            [
                pc / "target/debug/echo-server.exe",
                "--console",
                "--database",
                root / "probe.db",
                "--import",
                music,
            ],
            env=env,
            cwd=root,
        )
        self.received = lines(self.process)

    def send(self, command):
        self.process.stdin.write(command + "\n")
        self.process.stdin.flush()

    def wait(self, pattern, timeout=12):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            try:
                line = self.received.get(timeout=0.25)
            except queue.Empty:
                continue
            if line is None:
                raise RuntimeError("Windows ECHO Server exited")
            if re.search(pattern, line):
                return line
            # Never persist console URLs, pairing credentials or client identities.
            if line.startswith(
                ("Playback:", "link:", "pair:", "Echo Link unavailable")
            ):
                raise RuntimeError(line.split(":")[0] + " failed")
        raise TimeoutError("Waiting for the Windows console: " + pattern)

    def connect(self, port):
        self.wait("Import finished .*3 indexed")
        self.send("link port " + str(port))
        self.send(f"link origin http://127.0.0.1:{port}")
        self.wait("Echo Link pairing origin")
        self.send("link on")
        self.wait(f"Echo Link listening on port {port}")
        self.send("search EchoQA1226")
        self.wait("3 tracks on this page")
        print("Windows ECHO ready with three isolated silent tracks", flush=True)

    def close(self):
        if self.process.poll() is None:
            try:
                for command in ("stop", "link off", "quit"):
                    self.send(command)
                self.process.wait(timeout=7)
            except (BrokenPipeError, subprocess.TimeoutExpired):
                self.process.terminate()
                self.process.wait(timeout=4)


STEPS = {
    "playing": ("Playing", "A", "pause"),
    "paused": ("Paused", "A", None),
    "resumed": ("Playing", "A", None),
    "default": ("Playing", "B", None),
    "enabled": ("Playing", "C", None),
    "cancelled": ("Playing", "C", None),
    "disabled": ("Playing", "B", "next"),
    "reflected": ("Playing", "C", None),
    "dragging": ("Playing", "A", "next"),
    "sameSong": ("Playing", "A", None),
    "seekBase": ("Paused", "A", None),
    "seekCancel": ("Paused", "A", None),
    "seekSecond": ("Paused", "A", None),
    "seekHalf": ("Paused", "A", None),
}
EXTRA_SCREENS = {"queue", "catalog"}


def run(args, console):
    def adb(*cmd, data=None):
        return subprocess.run(
            ["adb", "-s", args.serial, *cmd],
            check=True,
            input=data,
            capture_output=True,
            timeout=9,
        ).stdout

    def reply(step, data="ok"):
        name = "files/echo-check-" + step
        adb(
            "shell",
            "-T",
            f"run-as {APP} sh -c 'umask 077 && cat > {name}.tmp && mv {name}.tmp {name}'",
            data=data.encode(),
        )

    def capture(step):
        raw = adb("shell", "dumpsys", "vibrator_manager").decode(errors="replace")
        # Recent entries include timestamps. Compare identities, since history can roll over.
        recent = raw.partition("Recent vibrations:")[2].partition(
            "Aggregated vibration history:"
        )[0]
        entries = {
            line.split("|", 1)[0].strip()
            for line in recent.splitlines()
            if APP in line
            and "usage: TOUCH" in line
            and re.search(r"\|\s*effect\s*\|", line)
        }
        if step != "playing" and not entries and not recent.strip():
            raise RuntimeError("No Android vibrator history available for this device")
        png = adb("exec-out", "screencap", "-p")
        if not png.startswith(b"\x89PNG") or not png.endswith(b"IEND\xaeB`\x82"):
            raise RuntimeError("Incomplete Android screenshot")
        (args.out / (step + ".png")).write_bytes(png)
        return entries

    flutter = shutil.which("flutter")
    if not flutter:
        raise RuntimeError("Flutter not found on PATH")
    app = launch(
        [
            flutter,
            "test",
            "--no-pub",
            "-r",
            "expanded",
            "-d",
            args.serial,
            "--dart-define=ECHO_REMOTE_CHECK=true",
            "--dart-define=ECHO_PREVIEW=false",
            "integration_test/echo_link_remote_test.dart",
        ],
    )
    messages = lines(app)
    results = []
    start = time.monotonic()
    completed = set()
    last = set()
    trace = args.out / "test.log"
    with trace.open("w", encoding="utf8") as log:
        try:
            while time.monotonic() - start < 250:
                try:
                    line = messages.get(timeout=1)
                except queue.Empty:
                    continue
                if line is None:
                    break
                if re.search(
                    "echo://|secret=|token=|Authorization:|pairingId=|#pair=",
                    line,
                    re.I,
                ):
                    continue
                log.write(line + "\n")
                log.flush()
                if re.search(
                    r"^(Running Gradle|Installing|Error:|All tests|.*?Some tests failed|.*?All tests passed)",
                    line,
                ):
                    print(line[:140], flush=True)
                marker = re.search(r"ECHO_REMOTE_CHECK (\w+)", line)
                if not marker:
                    continue
                step = marker.group(1)
                if step in completed:
                    continue
                completed.add(step)
                if step == "pair":
                    console.send("pair")
                    reply(step, console.wait("^echo://pair"))
                    print(
                        "Pairing delivered to the private Android app directory",
                        flush=True,
                    )
                    continue
                if step in EXTRA_SCREENS:
                    capture(step)
                    reply(step)
                    continue
                status, letter, command = STEPS[step]
                console.send("status")
                actual = console.wait(status + r".*EchoQA1226" + letter, timeout=4)
                entries = capture(step)
                count = len(entries - last) if step != "playing" else None
                row = dict(step=step, windows=actual, androidVibrations=count)
                results.append(row)
                print(row, flush=True)
                last = entries
                (args.out / "steps.json").write_text(
                    json.dumps(results, ensure_ascii=False, indent=2), encoding="utf8"
                )
                if command:
                    console.send(command)
                reply(step)
            if app.wait(timeout=5) or not completed.issuperset(
                STEPS.keys() | EXTRA_SCREENS
            ):
                raise RuntimeError("Remote check failed. See " + str(trace))
            expected = {
                "default": 0,
                "enabled": 1,
                "cancelled": 0,
                "disabled": 0,
                "reflected": 0,
                "dragging": 0,
                "sameSong": 0,
                "seekBase": 0,
                "seekCancel": 0,
                "seekSecond": 0,
                "seekHalf": 0,
            }
            for row in results:
                if (
                    row["step"] in expected
                    and row["androidVibrations"] != expected[row["step"]]
                ):
                    raise RuntimeError(
                        f"Unexpected Android touch feedback at {row['step']}. Check steps.json."
                    )
        finally:
            if app.poll() is None:
                app.terminate()
                app.wait(timeout=8)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--serial", required=True)
    parser.add_argument("--pc", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    # flutter test uninstalls its target. Protect any pre-existing debug app and user data.
    installed = subprocess.run(
        ["adb", "-s", args.serial, "shell", "pm", "list", "packages", APP],
        check=True,
        capture_output=True,
        text=True,
    )
    if f"package:{APP}" in installed.stdout.splitlines():
        parser.error(
            "Use a clean test device. The existing debug installation was left intact."
        )
    args.pc = args.pc.resolve()
    args.out = args.out.resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(
        prefix="session-", dir=args.out, ignore_cleanup_errors=True
    ) as folder:
        with socket.socket() as local:
            local.bind(("127.0.0.1", 0))
            port = local.getsockname()[1]
        pc = Console(args.pc, Path(folder))
        reverse = ["adb", "-s", args.serial, "reverse"]
        try:
            pc.connect(port)
            subprocess.run(
                [*reverse, "--no-rebind", f"tcp:{port}", f"tcp:{port}"], check=True
            )
            try:
                run(args, pc)
            finally:
                subprocess.run([*reverse, "--remove", f"tcp:{port}"])
        finally:
            pc.close()


if __name__ == "__main__":
    main()
