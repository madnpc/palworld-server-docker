"""Storage CLI. Locks shared with the container entrypoint and updater."""
import argparse
import fcntl
import os
import subprocess
import sys
import tarfile

import archives
import saves
from archives import ROOT, BACKUPS, archive, verify


def lock(directory, mode):
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(fd, mode | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(fd)
        raise


def main():
    parser = argparse.ArgumentParser(prog="palctl")
    groups = parser.add_subparsers(required=True, dest="group")
    backup = groups.add_parser("backup").add_subparsers(dest="action")
    backup.add_parser("create")
    backup.add_parser("list")
    backup.add_parser("verify").add_argument("file")
    prune = backup.add_parser("prune")
    prune.add_argument("days", type=int)
    prune.add_argument("--confirm", action="store_true")
    worlds = groups.add_parser("saves").add_subparsers(dest="action", required=True)
    worlds.add_parser("list")
    worlds.add_parser("flush")
    restore = worlds.add_parser("restore")
    restore.add_argument("file")
    restore.add_argument("--confirm", action="store_true", required=True)
    args = parser.parse_args()
    if args.group == "saves" and args.action != "restore":
        lock(ROOT, fcntl.LOCK_SH)
        if args.action == "flush":
            saves.flush()
        else:
            saves.worlds()
        return

    online = False
    try:
        lock(ROOT, fcntl.LOCK_EX)
    except BlockingIOError:
        if args.action == "restore":
            raise ValueError("Stop the game before restoring.")
        lock(ROOT, fcntl.LOCK_SH)
        online = True
    BACKUPS.mkdir(exist_ok=True)
    lock(BACKUPS, fcntl.LOCK_EX)
    if args.action == "restore":
        saves.restore(args.file)
    elif args.action == "list":
        for path in sorted(BACKUPS.glob("*.tar.gz"), reverse=True):
            if path.is_file() and not path.is_symlink():
                print(path.name, path.stat().st_size, "bytes")
    elif args.action == "verify":
        verify(archive(args.file))
        print("Verified", args.file)
    elif args.action == "prune":
        archives.prune(args.days, args.confirm)
    else:
        if online:
            saves.flush()
        archives.create()


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, EOFError, tarfile.TarError, subprocess.SubprocessError) as exc:
        sys.exit("Storage operation failed: " + str(exc))
