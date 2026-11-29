import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
THEME = "FHCompact.zsh-theme"


class FHCompactInstallTests(unittest.TestCase):
    def setUp(self):
        sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(sandbox.cleanup)
        self.home = Path(sandbox.name)
        self.custom = self.home / "custom themes"

    def install(self, **settings):
        return subprocess.run(
            [ROOT / "setup-fhcompact.zsh"],
            cwd=self.home,
            env={"HOME": str(self.home), "PATH": os.defpath, **settings},
            capture_output=True,
            text=True,
        )

    def test_first_install_and_rerun_preserve_user_configuration(self):
        zshrc = self.home / ".zshrc"
        zshrc.write_text('export EDITOR=vi\nZSH_THEME="josh"\n')
        before = zshrc.read_bytes()
        for settings, custom in [
            ({}, self.home / ".oh-my-zsh/custom"),
            ({"ZSH": str(self.home / "oh my zsh")}, self.home / "oh my zsh/custom"),
            ({"ZSH_CUSTOM": str(self.custom)}, self.custom),
        ]:
            with self.subTest(settings=settings):
                target = custom / "themes" / THEME
                first = self.install(**settings)
                self.assertEqual(first.returncode, 0, first.stderr)
                self.assertEqual(target.readlink(), ROOT / "themes" / THEME)
                inode = target.lstat().st_ino
                again = self.install(**settings)
                self.assertEqual(again.returncode, 0, again.stderr)
                self.assertEqual(target.lstat().st_ino, inode)
                self.assertEqual(zshrc.read_bytes(), before)

    def test_occupied_destination_and_shadow(self):
        target = self.custom / "themes" / THEME
        target.parent.mkdir(parents=True)

        def assert_conflict(path):
            result = self.install(ZSH_CUSTOM=str(self.custom))
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(str(path), result.stderr)

        target.mkdir()
        assert_conflict(target)
        target.rmdir()  # Must still be empty.

        other = self.home / "other"
        other.write_text("user theme")
        for referent in (other, self.home / "absent"):
            target.symlink_to(referent)
            assert_conflict(target)
            self.assertEqual(target.readlink(), referent)
            target.unlink()

        for file in (target, self.custom / THEME):
            file.write_text("existing")
            assert_conflict(file)
            self.assertEqual(file.read_text(), "existing")
            self.assertFalse(target.is_symlink())
            file.unlink()
