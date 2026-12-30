import os
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, mock

from cleanup_native import METAL, cleanup


class NativeCleanup(TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.root = self.base / "oddot-native.Abc12345"
        self.mount = self.root / METAL / ("a" * 40)
        self.mount.mkdir(parents=True)
        self.tool = self.mount / "Metal.xctoolchain"
        self.tool.touch()

    def test_ordinary_files_and_symlinks(self):
        outside = self.base / "outside"
        outside.mkdir()
        (outside / "keep").touch()
        (self.root / "link").symlink_to(outside)
        link = self.base / "oddot-native.Link1234"
        link.symlink_to(outside)
        for unsafe in [self.base, link]:
            with self.assertRaises(ValueError):
                cleanup(unsafe)
        cleanup(self.root)
        self.assertFalse(self.root.exists())
        self.assertTrue((outside / "keep").exists())

    def simulate_volume(self, path, flags):
        with mock.patch("os.path.ismount", side_effect=lambda p: p == path), \
                mock.patch("os.statvfs") as stats, mock.patch("os.scandir", wraps=os.scandir) as scan:
            stats.return_value.f_flag = flags
            cleanup(self.root)
            self.assertNotIn(mock.call(path), scan.call_args_list)

    def test_readonly_metal_preserves_only_mount_and_ancestors(self):
        scratch = self.root / "mobile"
        scratch.mkdir()
        (scratch / "object").touch()
        self.simulate_volume(self.mount, os.ST_RDONLY)
        self.assertTrue(self.tool.exists())
        self.assertFalse(scratch.exists())

    def test_unknown_or_writable_volumes_fail(self):
        for folder, flags in [(self.mount.parent, os.ST_RDONLY), (self.mount, 0)]:
            with self.assertRaises(RuntimeError):
                self.simulate_volume(folder, flags)
            self.assertTrue(self.tool.exists())

    def test_cleanup_errors_propagate(self):
        with mock.patch("os.unlink", side_effect=PermissionError):
            with self.assertRaises(PermissionError):
                cleanup(self.root)
