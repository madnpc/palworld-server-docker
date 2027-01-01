"""Backups compatible with the original Saved/ tar.gz format."""
import hashlib
import os
from pathlib import Path
import re
import tarfile
import tempfile
from datetime import datetime, timedelta

ROOT = Path("/palworld")
SAVED = ROOT / "Pal/Saved"
BACKUPS = ROOT / "backups"


def timestamp():
    return datetime.now().strftime("%Y-%m-%d_%H-%M-%S-%f")


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def archive(name):
    if not name.endswith(".tar.gz") or Path(name).name != name:
        raise ValueError("Specify a backup filename, not a path.")
    path = BACKUPS / name
    if path.is_symlink() or not path.is_file():
        raise ValueError("Backup not found or not a regular file.")
    return path


def managed(path):
    return re.fullmatch(r"palworld-save-\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d-\d{6}\.tar\.gz", path.name)


def checksum(path):
    return path.with_name(path.name + ".sha256")


def verify(path, dest=None):
    sidecar = checksum(path)
    if managed(path) or sidecar.exists():
        if sidecar.is_symlink() or sidecar.read_text().strip() != digest(path):
            raise ValueError("Backup SHA256 mismatch.")
    else:
        print("Warning: legacy archive without SHA256.")
    seen = set()
    world = False
    with tarfile.open(path, "r:gz") as tar:
        for item in tar:
            p = Path(item.name)
            if (not p.parts or p.parts[0] != "Saved" or ".." in p.parts
                    or not (item.isfile() or item.isdir()) or p in seen):
                raise ValueError("Unexpected or duplicate backup entry.")
            seen.add(p)
            if item.isdir() and dest is not None:
                (dest / p).mkdir(parents=True, exist_ok=True)
            if item.isfile():
                if (len(p.parts) == 5 and p.parts[:2] == ("Saved", "SaveGames")
                        and p.name == "Level.sav" and item.size):
                    world = True
                if dest is not None:
                    target = dest / p
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with target.open("xb") as f, tar.extractfile(item) as src:
                        while chunk := src.read(1024 * 1024):
                            f.write(chunk)
    if not world:
        raise ValueError("No nonempty SaveGames world in backup.")


def create():
    if not SAVED.is_dir() or SAVED.is_symlink() or SAVED.parent.is_symlink():
        raise ValueError("No Saved directory.")
    path = BACKUPS / ("palworld-save-" + timestamp() + ".tar.gz")
    with tempfile.TemporaryDirectory(dir=BACKUPS) as tmp:
        temp = Path(tmp) / path.name
        with tarfile.open(temp, "w:gz", compresslevel=3) as tar:
            def include(item):
                if "backup" in Path(item.name).parts:
                    return None
                if not (item.isdir() or item.isfile()):
                    raise ValueError("Unsupported link or special file in Saved.")
                return item
            tar.add(SAVED, arcname="Saved", filter=include)
        checksum(temp).write_text(digest(temp) + "\n")
        verify(temp)
        checksum(temp).rename(checksum(path))
        temp.rename(path)
    print(path.name)


def prune(days, confirm):
    if days < 1:
        raise ValueError("Retention must be at least one day.")
    cutoff = (datetime.now() - timedelta(days=days)).timestamp()
    files = sorted((p for p in BACKUPS.glob("palworld-save-*.tar.gz")
                    if not p.is_symlink() and p.is_file()
                    and managed(p)
                    and checksum(p).is_file()), key=lambda p: p.stat().st_mtime)
    if files:
        verify(files[-1])
    for path in files[:-1]:
        if path.stat().st_mtime < cutoff:
            print("Deleting" if confirm else "Would delete", path.name)
            if confirm:
                path.unlink()
                checksum(path).unlink()
