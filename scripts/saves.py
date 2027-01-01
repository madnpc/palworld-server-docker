"""Player worlds and offline recovery. Never shut down a running game."""
import os
from pathlib import Path
import subprocess
import tempfile

from archives import ROOT, SAVED, archive, timestamp, verify


def flush():
    if os.getenv("REST_API_ENABLED", "").lower() != "true":
        raise ValueError("Online save needs REST_API_ENABLED=true.")
    subprocess.run(["rest-cli", "save"], check=True, timeout=35)


def worlds():
    for level in sorted((SAVED / "SaveGames").glob("*/*/Level.sav")):
        print(level.parent.relative_to(SAVED), level.stat().st_size, "bytes")


def restore(name):
    path = archive(name)
    if SAVED.is_symlink() or SAVED.parent.is_symlink():
        raise ValueError("Refusing symlink in save path.")
    SAVED.parent.mkdir(exist_ok=True)
    old = ROOT / "backups" / ("before-restore-" + timestamp())
    with tempfile.TemporaryDirectory(dir=SAVED.parent) as tmp:
        verify(path, Path(tmp))
        previous = SAVED.exists()
        if previous:
            old.mkdir()
            SAVED.rename(old / "Saved")
        try:
            (Path(tmp) / "Saved").rename(SAVED)
        except OSError:
            if previous:
                (old / "Saved").rename(SAVED)
            raise
        print("Restored", path.name)
        if previous:
            print("Previous Saved retained in", old)
