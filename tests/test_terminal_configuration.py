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
if [[ -n $ZSH_THEME && -f "$ZSH_CUSTOM/$ZSH_THEME.zsh-theme" ]]; then
    source "$ZSH_CUSTOM/$ZSH_THEME.zsh-theme"
elif [[ -n $ZSH_THEME && -f "$ZSH_CUSTOM/themes/$ZSH_THEME.zsh-theme" ]]; then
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
        self.assertIn(">%f", self.interact('print -r -- "$PROMPT"'))

    def test_preview_reports_conflicts_before_creating_configuration(self):
        compiled = self.rc.with_name(".zshrc.zwc")
        compiled.write_bytes(b"compiled fixture")
        blocked = self.run_release("--plan", "--use-system-ls", check=False)
        self.assertNotEqual(blocked.returncode, 0)
        self.assertIn("compiled startup file", blocked.stderr)
        compiled.unlink()
        shadow = self.custom / "FHCompact.zsh-theme"
        shadow.write_text("# existing user file\n")
        blocked = self.run_release("--plan", "--use-system-ls", "--use-fhcompact", check=False)
        self.assertNotEqual(blocked.returncode, 0)
        self.assertIn("existing custom-root theme shadows FHCompact", blocked.stderr)
        self.assertFalse((self.home / ".config").exists())
        self.assertFalse(self.rc.exists())
        self.assertEqual(shadow.read_text(), "# existing user file\n")

    def test_rejects_explicitly_empty_zdotdir_before_installing(self):
        self.env["ZDOTDIR"] = ""
        blocked = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(blocked.returncode, 0)
        self.assertIn("ZDOTDIR is set but empty", blocked.stderr)
        self.assertFalse((self.home / ".config").exists())
        self.assertFalse((self.home / ".zshrc").exists())

    def test_existing_theme_and_unmanaged_edits_survive_apply_and_rollback(self):
        before = b'export ZSH="$HOME/.oh-my-zsh"\nZSH_THEME="personal"\nsource "$ZSH/oh-my-zsh.sh"\n'
        self.rc.write_bytes(before)
        (self.custom / "themes/personal.zsh-theme").write_text("PERSONAL_THEME=loaded\n")
        self.run_release("--apply", "--use-system-ls")
        self.assertIn("personal/loaded", self.interact('print -r -- "$ZSH_THEME/$PERSONAL_THEME"; alias ll'))
        self.rc.write_bytes(self.rc.read_bytes() + b'export USER_EDIT=preserved\n')
        self.run_release("--rollback")
        self.assertEqual(self.rc.read_bytes(), before + b'export USER_EDIT=preserved\n')

    def test_rollback_of_new_startup_file_preserves_appended_alias(self):
        self.run_release("--apply", "--use-system-ls")
        extra = b'alias trial_only="print local_preference"\n'
        self.rc.write_bytes(self.rc.read_bytes() + extra)
        self.run_release("--apply", "--use-system-ls")
        self.run_release("--rollback")
        self.assertEqual(self.rc.read_bytes(), extra)
        self.assertIn("local_preference", self.interact("alias trial_only"))

    def test_rollback_separates_appended_alias_from_unterminated_original_line(self):
        before = b'export ZSH="$HOME/.oh-my-zsh"\nsource "$ZSH/oh-my-zsh.sh"\n# local settings'
        extra = b'alias trial_only="print local_preference"\n'
        self.rc.write_bytes(before)
        self.run_release("--apply", "--use-system-ls")
        self.rc.write_bytes(self.rc.read_bytes() + extra)
        self.run_release("--rollback")
        self.assertEqual(self.rc.read_bytes(), before + b'\n' + extra)
        self.assertEqual(self.interact("trial_only").strip(), "local_preference")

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

    def test_migrates_known_checkout_link_and_standalone_listing_then_restores(self):
        checkout = self.root / "old checkout"
        (checkout / "themes").mkdir(parents=True)
        old_theme = checkout / "themes/FHCompact.zsh-theme"
        shutil.copyfile(ROOT / "themes/FHCompact.zsh-theme", old_theme)
        subprocess.run(["git", "init", "-q", checkout], check=True)
        subprocess.run([
            "git", "-C", checkout, "remote", "add", "origin",
            "https://github.com/farmerhunter/devenvtools.git",
        ], check=True)
        slot = self.custom / "themes/FHCompact.zsh-theme"
        slot.symlink_to(old_theme)
        old_module = self.home / "old listing module.zsh"
        old_module.write_text("# Managed by setup-ls-style-modular.zsh.\nalias ll='print legacy-list'\n")
        before = (
            'export ZSH="$HOME/.oh-my-zsh"\n'
            f"ZSH_CUSTOM='{self.custom}'\n"
            'ZSH_THEME="FHCompact"\nsource "$ZSH/oh-my-zsh.sh"\n'
            '# >>> managed-zsh-module-ls-style >>>\n'
            f"[[ -f '{old_module}' ]] && source '{old_module}'\n"
            '# <<< managed-zsh-module-ls-style <<<\n'
        )
        self.rc.write_text(before)
        fake_bin = self.root / "bridge fault"
        fake_bin.mkdir()
        fake_cat = fake_bin / "cat"
        real_cat = shutil.which("cat")
        fake_cat.write_text(f"""#!/bin/sh
case "${{1-}}" in */theme-loader) printf 'incomplete theme'; exit 73 ;; esac
exec "{real_cat}" "$@"
""")
        fake_cat.chmod(0o755)
        self.env["PATH"] = str(fake_bin) + os.pathsep + os.environ["PATH"]
        failed = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(failed.returncode, 0)
        self.assertIn("cannot stage theme file", failed.stderr)
        self.assertFalse((self.custom / "FHCompact.zsh-theme").exists())
        self.assertEqual(self.rc.read_text(), before)
        self.assertEqual(slot.readlink(), old_theme)
        self.assertIn("legacy-list", self.interact("typeset -f fhcompact_print_context >/dev/null && alias ll"))
        self.env["PATH"] = os.environ["PATH"]
        self.install_move_fault("before")
        failed = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(self.rc.read_text(), before)
        self.assertEqual(slot.readlink(), old_theme)
        self.env["PATH"] = os.environ["PATH"]
        result = self.run_release("--apply", "--use-system-ls")
        self.assertIn("Migrating standalone listing", result.stdout)
        self.assertEqual(slot.readlink(), old_theme)
        self.assertNotIn("managed-zsh-module-ls-style", self.rc.read_text())
        checkout.rename(self.root / "checkout relocated")
        self.assertIn("ls ", self.interact("typeset -f fhcompact_print_context >/dev/null; alias ll"))
        self.run_release("--rollback")
        self.assertEqual(self.rc.read_text(), before)
        self.assertEqual(slot.readlink(), old_theme)
        self.assertIn("legacy-list", self.interact("typeset -f fhcompact_print_context >/dev/null; alias ll"))

    def test_new_release_switches_resources_without_resetting_theme_or_alias(self):
        self.run_release("--apply", "--use-system-ls")
        original = self.rc.read_text()
        (self.custom / "themes/personal.zsh-theme").write_text("PERSONAL_THEME=loaded\n")
        user_selection = original.replace('ZSH_THEME="FHCompact"', 'ZSH_THEME="personal"')
        user_selection += "alias ll='print custom-list'\n"
        self.rc.write_text(user_selection)
        release = self.root / "new release"
        subprocess.run([SH, BUILDER, "configuration-next", "a" * 40, release], check=True)
        self.artifact = release / "terminal-setup.sh"
        self.run_release("--apply", "--use-system-ls")
        updated = self.rc.read_text()
        self.assertNotEqual(updated, user_selection)
        self.assertIn('ZSH_THEME="personal"', updated)
        self.assertIn("custom-list", self.interact("alias ll"))
        self.run_release("--rollback")
        self.assertEqual(self.rc.read_text(), user_selection)

    def install_move_fault(self, phase):
        fake_bin = self.root / "fake bin"
        fake_bin.mkdir(exist_ok=True)
        real_mv = shutil.which("mv")
        fake_mv = fake_bin / "mv"
        fake_mv.write_text(f"""#!/bin/sh
for last do :; done
if [ "$last" = "$TEST_STARTUP_FILE" ]; then
    if [ "$MOVE_PHASE" = before ]; then exit 71; fi
    "{real_mv}" "$@" || exit
    kill -TERM "$PPID"
    exit 72
fi
exec "{real_mv}" "$@"
""")
        fake_mv.chmod(0o755)
        self.env["PATH"] = str(fake_bin) + os.pathsep + os.environ["PATH"]
        self.env["MOVE_PHASE"] = phase
        self.env["TEST_STARTUP_FILE"] = str(self.rc.resolve())

    def test_interruption_before_replace_preserves_previous_startup_and_allows_retry(self):
        self.install_move_fault("before")
        broken = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(broken.returncode, 0)
        self.assertFalse(self.rc.exists())
        self.env["PATH"] = os.environ["PATH"]
        self.run_release("--apply", "--use-system-ls")
        self.assertIn("ls ", self.interact("alias ll"))

    def test_interruption_after_replace_recovers_the_current_record(self):
        self.install_move_fault("after")
        broken = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(broken.returncode, 0)
        committed = self.rc.read_bytes()
        self.env["PATH"] = os.environ["PATH"]
        result = self.run_release("--apply", "--use-system-ls")
        self.assertIn("Configuration already current", result.stdout)
        self.assertEqual(self.rc.read_bytes(), committed)
        self.assertIn("ls ", self.interact("alias ll"))

    def test_lock_contention_leaves_the_startup_file_untouched(self):
        self.run_release("--apply", "--use-system-ls")
        before = self.rc.read_bytes()
        lock = self.home / ".config/devenvtools/terminal/lock"
        locker = subprocess.Popen(
            [ZSH, "-fc", 'zmodload zsh/system && zsystem flock -t 0 -f held "$1" && print ready && read -r', "lock", lock],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        try:
            self.assertEqual(locker.stdout.readline(), "ready\n")
            blocked = self.run_release("--apply", "--use-system-ls", check=False)
            self.assertNotEqual(blocked.returncode, 0)
            self.assertIn("another terminal configuration operation", blocked.stderr)
            self.assertEqual(self.rc.read_bytes(), before)
        finally:
            locker.communicate("\n", timeout=5)

    def test_checks_startup_file_metadata_again_before_replace(self):
        before = b'export ZSH="$HOME/.oh-my-zsh"\nsource "$ZSH/oh-my-zsh.sh"\n'
        self.rc.write_bytes(before)
        self.rc.chmod(0o600)
        fake_bin = self.root / "metadata fault"
        fake_bin.mkdir()
        fake_mv = fake_bin / "mv"
        real_mv = shutil.which("mv")
        real_chmod = shutil.which("chmod")
        fake_mv.write_text(f"""#!/bin/sh
for last do :; done
case "$last" in */pending) "{real_chmod}" 640 "$TEST_STARTUP_FILE" || exit ;; esac
exec "{real_mv}" "$@"
""")
        fake_mv.chmod(0o755)
        self.env["PATH"] = str(fake_bin) + os.pathsep + os.environ["PATH"]
        self.env["TEST_STARTUP_FILE"] = str(self.rc)
        blocked = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(blocked.returncode, 0)
        self.assertIn("startup file changed", blocked.stderr)
        self.assertEqual(self.rc.read_bytes(), before)
        self.assertEqual(self.rc.stat().st_mode & 0o777, 0o640)
        self.env["PATH"] = os.environ["PATH"]
        self.run_release("--apply", "--use-system-ls")
        self.assertEqual(self.rc.stat().st_mode & 0o777, 0o640)

    def test_asset_write_failure_never_reports_ready_or_configures_startup(self):
        fake_bin = self.root / "asset fault"
        fake_bin.mkdir()
        fake_cat = fake_bin / "cat"
        real_cat = shutil.which("cat")
        fake_cat.write_text(f"""#!/bin/sh
if [ "$#" -ne 0 ]; then exec "{real_cat}" "$@"; fi
IFS= read -r first || exit 1
printf '%s\\n' "$first"
if [ "$first" = "zmodload zsh/datetime" ]; then exit 73; fi
exec "{real_cat}"
""")
        fake_cat.chmod(0o755)
        self.env["PATH"] = str(fake_bin) + os.pathsep + os.environ["PATH"]
        self.env["TMPDIR"] = str(self.root)
        failed = self.run_release("--apply", "--use-system-ls", check=False)
        self.assertNotEqual(failed.returncode, 0)
        self.assertIn("could not write embedded release assets", failed.stderr)
        self.assertFalse(self.rc.exists())
        files = list(self.root.glob("devenvtools-terminal.*/prepared/result/format"))
        self.assertEqual(len(files), 1)
        self.assertFalse(files[0].with_name("status").exists())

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
