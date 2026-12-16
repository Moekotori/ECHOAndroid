"""Forward the playback module's root build entry to its pinned source."""
from pathlib import Path
import runpy


if __name__ == "__main__":
    script = Path(__file__).resolve().parents[2] / "third_party/echoandroid/scripts/build-ffmpeg.py"
    runpy.run_path(str(script), run_name="__main__")
