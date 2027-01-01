"""Run inside a disposable networkless image, never on an installed server."""
import os
from pathlib import Path
import subprocess
import unittest
from tempfile import TemporaryDirectory
from unittest.mock import patch

import server_install as app


class Startup(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.calls = []
        self.version = "42"
        self.fail = set()
        (self.root / "steamcmd.sh").touch()
        for ctx in (patch.object(app, "ROOT", self.root),
                    patch.object(app, "STEAM", self.root),
                    patch.object(app.shutil, "which", return_value="/usr/local/bin/DepotDownloader"),
                    patch.dict(os.environ, {}, clear=True),
                    patch.object(app.subprocess, "run", self.download),
                    patch.object(app.subprocess, "check_output", self.query)):
            ctx.start()
            self.addCleanup(ctx.stop)
        self.game(self.root)

    def game(self, folder, version="42"):
        for f in (app.LAUNCHER, app.BINARY):
            path = folder / f
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(version)
            path.chmod(0o755)
        acf = folder / app.ACF
        acf.parent.mkdir(exist_ok=True)
        acf.write_text('"2394012" { "manifest" "' + version + '" } "1006" { "manifest" "777" }')

    def query(self, args, timeout):
        self.calls.append("query")
        self.assertIn("--max-time", args)
        self.assertLessEqual(timeout, 8)
        if "query" in self.fail:
            raise subprocess.TimeoutExpired("curl", timeout)
        return app.json.dumps({"data": {"2394010": {"depots": {
            "2394012": {"manifests": {"public": {"gid": self.version}}}}}}})

    def download(self, cmd):
        self.assertEqual(cmd[0], "timeout")
        depot = "DepotDownloader" in cmd
        tool = "depot" if depot else "steam"
        self.calls.append(tool)
        folder = Path(cmd[cmd.index("-dir" if depot else "+force_install_dir") + 1])
        self.assertNotEqual(folder, self.root)
        self.assertFalse((folder / "Pal/Saved").exists())
        self.assertFalse((folder / "Pal/Content/Paks/~mods").exists())
        self.assertEqual("validate" in cmd or "-validate" in cmd, "repair" in app.sys.argv)
        self.game(folder, self.version)
        if depot:
            (folder / ".DepotDownloader").mkdir()
            (folder / ".DepotDownloader/2394012_43.manifest").write_text("fixture")
        return subprocess.CompletedProcess(cmd, int(tool in self.fail))

    def invoke(self, action="apply"):
        with patch.object(app.sys, "argv", ["install", action]):
            return app.main()

    def test_default_and_missing_acf(self):
        self.invoke("install")
        (self.root / app.ACF).unlink()
        os.environ["UPDATE_ON_BOOT"] = "true"
        self.invoke()
        self.assertEqual(self.calls, [])

    def test_up_to_date(self):
        os.environ["UPDATE_ON_BOOT"] = "True"
        self.invoke()
        self.assertEqual(self.calls, ["query"])

    def test_timeout_and_invalid_response(self):
        os.environ["UPDATE_ON_BOOT"] = "true"
        self.fail = {"query"}
        with self.assertRaises(subprocess.TimeoutExpired):
            self.invoke()
        self.fail.clear()
        self.version = "invalid"
        with self.assertRaises(ValueError):
            self.invoke()
        self.assertEqual(self.calls, ["query", "query"])
        self.assertEqual(app.manifest(self.root), "42")

    def test_repeated_apply_downloads_once(self):
        self.version = "43"
        for name in ("Pal/Saved/world", "Pal/Content/Paks/~mods/mod.pak", "backups/save"):
            f = self.root / name
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text("keep")
        self.invoke()
        self.invoke()
        self.assertEqual(self.calls, ["query", "steam", "query"])
        self.assertEqual(app.manifest(self.root), "43")
        for name in ("Pal/Saved/world", "Pal/Content/Paks/~mods/mod.pak", "backups/save"):
            self.assertEqual((self.root / name).read_text(), "keep")

    def test_first_install_and_repair(self):
        (self.root / app.BINARY).unlink()
        self.invoke("install")
        self.invoke("repair")
        self.assertEqual(self.calls, ["steam", "steam"])

    def test_existing_pin_offline(self):
        with patch.object(app, "TARGET", "42"):
            self.invoke()
        self.assertEqual(self.calls, [])

    def test_maintenance_without_steam(self):
        (app.STEAM / "steamcmd.sh").unlink()
        os.environ["USE_DEPOT_DOWNLOADER"] = "false"
        self.version = "43"
        self.invoke()
        self.assertEqual(self.calls, ["query", "depot"])

    def test_one_fallback_without_second_login(self):
        self.version = "43"
        self.fail = {"steam"}
        self.invoke()
        self.assertEqual(self.calls, ["query", "steam", "depot"])
        self.assertEqual(app.manifest(self.root), "43")

    def test_failed_download_keeps_live_files(self):
        self.version = "43"
        self.fail = {"steam", "depot"}
        with self.assertRaises(RuntimeError):
            self.invoke()
        self.assertEqual(app.manifest(self.root), "42")
        self.assertEqual((self.root / app.BINARY).read_text(), "42")

    def test_publish_error_rolls_back(self):
        self.version = "43"
        replace = os.replace
        def fail_on_manifest(src, dest):
            if dest == self.root / app.ACF:
                raise OSError("simulated full disk")
            replace(src, dest)
        with patch.object(app.os, "replace", fail_on_manifest), self.assertRaises(OSError):
            self.invoke()
        for f in (app.BINARY, app.LAUNCHER):
            self.assertEqual((self.root / f).read_text(), "42")
        self.assertEqual(app.manifest(self.root), "42")


if __name__ == "__main__":
    unittest.main()
