"""Local-first Palworld startup. Version queries never install or remove files."""
import argparse
import filecmp
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path("/palworld")
ACF = Path("steamapps/appmanifest_2394010.acf")
BINARY = Path("Pal/Binaries/Linux/PalServer-Linux-Shipping")
LAUNCHER = Path("PalServer.sh")
PENDING = ROOT / ".update-request"
STEAM = Path("/home/steam/steamcmd")
API = "https://api.steamcmd.net/v1/info/2394010"
TARGET = os.getenv("TARGET_MANIFEST_ID", "")
BETA = not TARGET and os.getenv("INSTALL_BETA_INSIDER", "").lower() == "true"
BRANCH = "insiderprogram" if BETA else "public"


def log(message):
    print("[palworld] " + message, flush=True)


def installed(root):
    return all(not (root / p).is_symlink() and (root / p).is_file() and (root / p).stat().st_size
               and os.access(root / p, os.X_OK) for p in (LAUNCHER, BINARY))


def manifest(root):
    file = root / ACF
    if not file.is_file() or file.is_symlink():
        return None
    match = re.search(r'"2394012"\s*\{[^{}]*?"manifest"\s*"([1-9][0-9]*)"', file.read_text(errors="replace"))
    return match[1] if match else None


def requested_version():
    if TARGET:
        if not re.fullmatch("[1-9][0-9]{0,19}", TARGET):
            raise ValueError("Invalid TARGET_MANIFEST_ID")
        return TARGET
    # Query failure is distinct from an available update. No redirects to third parties.
    data = subprocess.check_output(["curl", "-fsS", "--connect-timeout", "3",
                                    "--max-time", "6", "--max-filesize", "2097152", API], timeout=8)
    gid = json.loads(data)["data"]["2394010"]["depots"]["2394012"]["manifests"][BRANCH]["gid"]
    if not re.fullmatch("[1-9][0-9]{0,19}", str(gid)):
        raise ValueError("Invalid depot ID")
    return str(gid)


def check():
    current = manifest(ROOT)
    if current is None and not TARGET:
        log("No reliable local manifest. Skipping automatic update; use explicit repair.")
        return 2
    latest = requested_version()
    if current == latest:
        log(f"Already at depot {latest}.")
        return 1
    log(f"Update available: {current} -> {latest}")
    return 0


def preserve(path):
    return path.parts[:2] == ("Pal", "Saved") or path.parts[0] in {
        "backups", "mods", "Mods", ".DepotDownloader", ".update-request"
    } or "~mods" in path.parts or "LogicMods" in path.parts


def seed(stage):
    # Copy, never hardlink, writable Steam files. Do not follow local symlinks.
    def exclude(directory, names):
        return [n for n in names if (Path(directory) / n).is_symlink()
                or preserve((Path(directory) / n).relative_to(ROOT))]
    for name in ("Engine", "Pal", "linux64", "steamapps"):
        src = ROOT / name
        if src.is_dir() and not src.is_symlink():
            shutil.copytree(src, stage / name, ignore=exclude)
    for src in ROOT.iterdir():
        if not src.is_symlink() and src.is_file() and src.suffix in (".sh", ".so", ".txt", ".ini"):
            shutil.copy2(src, stage / src.name)


def download(stage, depot, repair):
    if TARGET and not (os.getenv("STEAM_USERNAME") and os.getenv("STEAM_PASSWORD")):
        raise ValueError("Pinned installs require Steam credentials")
    login = [os.getenv("STEAM_USERNAME"), os.getenv("STEAM_PASSWORD")] if TARGET else ["anonymous"]
    if depot:
        cmd = ["DepotDownloader", "-app", "2394010", "-os", "linux", "-osarch", "64",
               "-dir", str(stage)]
        if TARGET:
            cmd += ["-username", login[0], "-password", login[1], "-depot", "2394012", "-manifest", TARGET]
        elif BETA:
            cmd += ["-branch", BRANCH]
        if repair:
            cmd.append("-validate")
    else:
        cmd = [str(STEAM / "steamcmd.sh"), "+@sSteamCmdForcePlatformType", "linux",
               "+@sSteamCmdForcePlatformBitness", "64", "+force_install_dir", str(stage),
               "+login", *login]
        if TARGET:
            cmd += ["+download_depot", "2394010", "2394012", TARGET]
        else:
            cmd += ["+app_update", "2394010"]
            if BETA:
                cmd += ["-beta", BRANCH]
            if repair:
                cmd.append("validate")
        cmd += ["+quit"]
    log("Downloading with " + cmd[0])
    # GNU timeout signals the whole subprocess group, including steamcmd.sh children.
    result = subprocess.run(["timeout", "-k", "15", "900", *cmd])
    if result.returncode:
        raise RuntimeError(f"downloader exit {result.returncode}")
    if TARGET and not depot:
        shutil.copytree(STEAM / "linux32/steamapps/content/app_2394010/depot_2394012",
                        stage, dirs_exist_ok=True)
    if any(item.is_symlink() for item in stage.rglob("*")):
        raise RuntimeError("Unexpected symlink in download")
    if depot or TARGET:
        gid = TARGET
        if depot:
            # The clean stage has only manifests from this transfer (DepotDownloader 3.4).
            files = list((stage / ".DepotDownloader").glob("2394012_*.manifest"))
            if len(files) != 1 or not files[0].stat().st_size:
                raise RuntimeError("Missing or ambiguous downloaded manifest")
            gid = files[0].stem.split("_")[-1]
            if TARGET and gid != TARGET:
                raise RuntimeError("Downloaded version differs from pin")
        if not re.fullmatch("[1-9][0-9]{0,19}", gid):
            raise RuntimeError("Invalid downloaded manifest")
        (stage / ACF).parent.mkdir(exist_ok=True)
        (stage / ACF).write_text('"AppState"\n{\n"appid" "2394010"\n"InstalledDepots"\n'
                                 '{\n"2394012"\n{\n"manifest" "' + gid + '"\n}\n}\n}\n')
    for path in (LAUNCHER, BINARY):
        file = stage / path
        if not file.is_file() or file.is_symlink():
            raise RuntimeError("Incomplete download")
        file.chmod(0o755)
    if not installed(stage) or not manifest(stage):
        raise RuntimeError("Server or depot metadata missing")


def publish(stage, rollback):
    # Promote the manifest last. Never delete files absent from the download.
    changed = []
    try:
        for src in sorted(stage.rglob("*"), key=lambda p: p == stage / ACF):
            rel = src.relative_to(stage)
            if preserve(rel):
                continue
            dest = ROOT / rel
            if src.is_symlink() or dest.is_symlink() or dest.parent.resolve() != dest.parent:
                raise OSError("Refusing symlink in update path")
            if src.is_dir():
                dest.mkdir(exist_ok=True)
                continue
            if not src.is_file():
                raise OSError("Unexpected file type")
            old = None
            if dest.exists():
                if (rel != ACF and src.stat().st_mode == dest.stat().st_mode
                        and filecmp.cmp(src, dest, shallow=False)):
                    continue
                old = rollback / rel
                old.parent.mkdir(parents=True, exist_ok=True)
                os.link(dest, old)
            os.replace(src, dest)
            changed.append((dest, old))
    except BaseException:
        for dest, old in reversed(changed):
            if old:
                os.replace(old, dest)
            else:
                dest.unlink()
        raise


def install(repair, previous=None):
    force_depot = os.getenv("USE_DEPOT_DOWNLOADER", "").lower() == "true" or (
        os.uname().machine == "aarch64" and os.sysconf("SC_PAGE_SIZE") != 4096)
    for depot in ([True] if force_depot else [False, True]):
        with tempfile.TemporaryDirectory(dir=ROOT, prefix=".pal-install-") as tmp:
            stage = Path(tmp) / "game"
            stage.mkdir()
            if installed(ROOT) and not TARGET and not depot and not repair:
                seed(stage)
            try:
                download(stage, depot, repair)
                if previous and manifest(stage) == previous:
                    raise RuntimeError("Unchanged depot after update")
            except RuntimeError as exc:
                if depot:
                    raise
                log(f"SteamCMD failed ({exc}); retrying in a clean staging directory.")
                continue
            publish(stage, Path(tmp) / "previous")
            log("Installed depot " + manifest(ROOT))
            return


def notify(phase, status):
    if not os.getenv("DISCORD_WEBHOOK_URL"):
        return
    key = f"DISCORD_{phase}_UPDATE_BOOT_MESSAGE"
    message = "Server update failed" if status == "failure" else os.getenv(key, "")
    try:
        subprocess.run(["/home/steam/server/discord.sh", "Install", message, status,
                        os.getenv(key + "_ENABLED", ""), os.getenv(key + "_URL", "")], timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        log("Update notification unavailable.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["check", "boot", "repair"])
    action = parser.parse_args().action
    if action == "check":
        return check()
    ready = installed(ROOT)
    pending = PENDING.exists()
    if pending and action == "boot":
        PENDING.unlink()
    repair = action == "repair"
    if ready and not repair:
        if not (pending or TARGET or os.getenv("UPDATE_ON_BOOT", "").lower() == "true"):
            log("Starting local installation without Steam.")
            return 0
        try:
            if check() != 0:
                return 0
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
            if TARGET:
                raise
            log("Version check unavailable; starting local installation.")
            return 0
    notify("PRE", "in-progress")
    try:
        install(repair, manifest(ROOT) if ready and not repair else None)
    except Exception:
        notify("POST", "failure")
        raise
    notify("POST", "success")
    return 0


if __name__ == "__main__":
    try:
        lock = os.open(ROOT, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit("Installation already in progress.")
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError, RuntimeError, subprocess.SubprocessError) as exc:
        # Never log subprocess arguments: pinned installs may use credentials.
        detail = str(exc) if isinstance(exc, RuntimeError) else type(exc).__name__
        log(f"Update failed ({detail}).")
        if sys.argv[1:] == ["boot"] and installed(ROOT) and not TARGET:
            log("Starting previous installation.")
            sys.exit(0)
        sys.exit(2)
