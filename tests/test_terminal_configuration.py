import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
BUILDER = ROOT / "tools/terminal-setup/build-release.sh"
SH = shutil.which("dash") or "/bin/sh"
ZSH = shutil.which("zsh")


@unittest.skipUnless(ZSH, "interactive configuration tests require zsh")
class TerminalConfigurationTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory(prefix="terminal-config-")
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)
        self.home = self.root / "home with spaces"
        self.home.mkdir()
        self.dot = self.home / "zsh config"
        self.dot.mkdir()
        self.rc = self.dot / ".zshrc"
        self.omz = self.home / ".oh-my-zsh"
        self.omz.mkdir()
        self.custom = self.home / "custom themes"
        (self.custom / "themes").mkdir(parents=True)
        (self.omz / "oh-my-zsh.sh").write_text('''
git_current_branch() { return 1; }
if [[ -n $ZSH_THEME && -f "$ZSH_CUSTOM/themes/$ZSH_THEME.zsh-theme" ]]; then
    source "$ZSH_CUSTOM/themes/$ZSH_THEME.zsh-theme"
fi
''')
        self.env = {
            "HOME": str(self.home), "ZDOTDIR": str(self.dot),
            "PATH": os.environ["PATH"], "LC_ALL": "C",
        }
        release = self.root / "release"
        subprocess.run([SH, BUILDER, "configuration-test", "a" * 40, release], check=True)
        self.artifact = release / "terminal-setup.sh"

    def run_release(self, *options, check=True):
        result = subprocess.run(
            [SH, self.artifact, "--custom-dir", self.custom, *options],
            cwd=self.home, env=self.env, capture_output=True, text=True,
        )
        if check:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def interact(self, command):
        result = subprocess.run(
            [ZSH, "-ic", command], cwd=self.home, env=self.env, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def test_new_startup_file_loads_theme_and_explicit_system_ls(self):
        self.run_release("--apply", "--use-system-ls")
        output = self.interact('print -r -- "$ZSH_THEME"; alias ll; typeset -f fhcompact_print_context >/dev/null')
        self.assertIn("FHCompact", output)
        self.assertIn("ls ", output)
        self.assertNotIn("eza ", output)

    def test_existing_theme_and_unmanaged_edits_survive_apply_and_rollback(self):
        before = b'export ZSH="$HOME/.oh-my-zsh"\nZSH_THEME="personal"\nsource "$ZSH/oh-my-zsh.sh"\n'
        self.rc.write_bytes(before)
        (self.custom / "themes/personal.zsh-theme").write_text("PERSONAL_THEME=loaded\n")
        self.run_release("--apply", "--use-system-ls")
        self.assertIn("personal/loaded", self.interact('print -r -- "$ZSH_THEME/$PERSONAL_THEME"; alias ll'))
        self.rc.write_bytes(self.rc.read_bytes() + b'export USER_EDIT=preserved\n')
        self.run_release("--rollback")
        self.assertEqual(self.rc.read_bytes(), before + b'export USER_EDIT=preserved\n')

    def test_repeat_preserves_chosen_theme_and_alias_after_managed_listing(self):
        self.run_release("--apply", "--use-system-ls")
        (self.custom / "themes/personal.zsh-theme").write_text("PERSONAL_THEME=loaded\n")
        changed = self.rc.read_text().replace('ZSH_THEME="FHCompact"', 'ZSH_THEME="personal"')
        changed += "alias ll='print custom-list'\n"
        self.rc.write_text(changed)
        result = self.run_release("--apply", "--use-system-ls")
        self.assertIn("Configuration already current", result.stdout)
        self.assertEqual(self.rc.read_text(), changed)
        self.assertIn("personal/loaded", self.interact('print -r -- "$ZSH_THEME/$PERSONAL_THEME"; alias ll'))
        self.assertIn("custom-list", self.interact("alias ll"))

    def test_unrecognized_source_and_modified_managed_block_are_preserved(self):
        unknown = 'source "$(choose-init)/oh-my-zsh.sh"\n'
        self.rc.write_text(unknown)
        result = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.rc.read_text(), unknown)
        self.rc.write_text('')
        self.run_release("--apply", "--use-system-ls")
        changed = self.rc.read_text().replace("DEVENVTOOLS_FHCOMPACT=", "USER_FHCOMPACT=")
        self.rc.write_text(changed)
        result = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("managed boot block changed", result.stderr)
        self.assertEqual(self.rc.read_text(), changed)


if __name__ == "__main__":
    unittest.main()
