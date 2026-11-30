import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
BUILDER = ROOT / "tools/terminal-setup/build-release.sh"
PIN = "a" * 40
SHELL = shutil.which("dash") or "/bin/sh"


class TerminalBootstrapTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="terminal-setup-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.home = self.root / "home with spaces"
        self.home.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.release = self.root / "release"
        self.artifact = self.release / "terminal-setup.sh"
        self.trace = self.root / "trace"
        self.stage = self.root / "prepare with spaces"
        self.rc = self.home / ".zshrc"
        self.rc.write_bytes(b'SOURCE_MUST_NOT_RUN=1\nZSH_THEME="user"\n')
        self.omz = self.home / "custom oh my zsh"
        self.omz.mkdir()
        (self.omz / "oh-my-zsh.sh").write_text('exit 99\n')
        self.env = {
            "PATH": str(self.bin),
            "HOME": str(self.home),
            "TRACE": str(self.trace),
            "MOCK_BIN": str(self.bin),
            "MOCK_PIN": PIN,
            "LC_ALL": "C",
        }
        for command in ("cat", "mkdir", "mv", "readlink"):
            (self.bin / command).symlink_to(shutil.which(command))
        self.host("Darwin", "arm64")

    def fake(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def host(self, os_name, arch):
        self.fake("uname", f'case "$1" in -s) echo {os_name};; -m) echo {arch};; esac')

    def linux(self, candidate="1.0", fail_install=""):
        self.host("Linux", "x86_64")
        self.fake("id", "echo 1000")
        awk = shutil.which("awk")
        self.fake("awk", f'''
for arg do
    if [ "$arg" = /etc/os-release ]; then
        echo ubuntu:24.04
        exit 0
    fi
done
exec "{awk}" "$@"
''')
        self.fake("sudo", 'echo "sudo $*" >> "$TRACE"; exec "$@"')
        self.fake("apt-cache", f'if [ -n "{candidate}" ]; then echo "  Candidate: {candidate}"; fi')
        self.fake("apt-get", f'''
echo "apt-get $*" >> "$TRACE"
if [ "$1" = install ]; then
    [ "$4" != "{fail_install}" ] || exit 1
    cat > "$MOCK_BIN/$4" <<'PACKAGE'
#!/bin/sh
case "${{0##*/}}:$1" in
    git:init) mkdir "$3" ;;
    git:-C)
        case "$3" in
            fetch) echo "$*" >> "$TRACE" ;;
            rev-parse) echo "$MOCK_PIN" ;;
            *) echo '# staged' > "$2/oh-my-zsh.sh" ;;
        esac
        ;;
    eza:--help) echo '--group-directories-first --icons --git --time-style --sort --tree --level' ;;
    *) echo "$0 1.0" ;;
esac
PACKAGE
    "{shutil.which("chmod")}" +x "$MOCK_BIN/$4"
fi
''')

    def deps(self, eza_help="--group-directories-first --icons --git --time-style --sort --tree --level"):
        self.fake("git", "echo git 1.0")
        self.fake("zsh", "echo zsh 1.0")
        self.fake("eza", f'if [ "$1" = --help ]; then echo "{eza_help}"; else echo eza 1.0; fi')

    def build(self, pin=PIN):
        return subprocess.run(
            [SHELL, BUILDER, "v1-test", pin, self.release],
            check=True, capture_output=True, text=True,
        )

    def run_release(self, *args, reuse_omz=True):
        if not self.artifact.exists():
            self.build()
        extra = ["--omz-dir", self.omz] if reuse_omz else []
        return subprocess.run(
            [SHELL, self.artifact, *extra, *args],
            cwd=self.root, env=self.env, capture_output=True, text=True,
        )

    def assert_original_rc(self):
        self.assertEqual(self.rc.read_bytes(), b'SOURCE_MUST_NOT_RUN=1\nZSH_THEME="user"\n')

    def test_release_checksum_detects_truncation_and_corruption(self):
        self.build()
        original = self.artifact.read_bytes()
        expected = f"{hashlib.sha256(original).hexdigest()}  terminal-setup.sh\n"
        self.assertEqual((self.release / "SHA256SUMS").read_text().split()[0], expected.split()[0])
        checker = shutil.which("sha256sum")
        command = [checker, "-c", "SHA256SUMS"] if checker else [
            shutil.which("shasum"), "-a", "256", "-c", "SHA256SUMS"
        ]
        good = subprocess.run(command, cwd=self.release, capture_output=True)
        self.assertEqual(good.returncode, 0, good.stderr)
        for altered in (original[:100], original + b"\n# altered\n"):
            self.artifact.write_bytes(altered)
            bad = subprocess.run(command, cwd=self.release, capture_output=True)
            self.assertNotEqual(bad.returncode, 0)

    def test_ubuntu_preview_works_without_git_and_zsh_or_package_side_effects(self):
        self.linux()
        before = set(self.home.iterdir())
        result = self.run_release("--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Missing packages: git zsh eza", result.stdout)
        self.assertIn("Elevation: sudo", result.stdout)
        self.assertFalse(self.trace.exists())
        self.assertEqual(set(self.home.iterdir()), before)
        self.assert_original_rc()

    def test_apt_preview_distinguishes_cache_states_without_elevation(self):
        for candidate, evidence in (
            ("1.0", "cached candidate 1.0"),
            ("(none)", "no candidate in current cache"),
            ("", "unknown until cache refresh"),
        ):
            with self.subTest(candidate=candidate):
                self.linux(candidate=candidate)
                result = self.run_release("--plan")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"apt git: {evidence}", result.stdout)
                self.assertFalse(self.trace.exists())

    def test_rejects_absent_shell_and_omz_targets_before_package_commands(self):
        self.linux()
        zdotdir = self.home / "zsh config"
        zdotdir.mkdir()
        self.env["ZDOTDIR"] = str(zdotdir)
        alias_dir = self.root / "alias"
        alias_dir.symlink_to(zdotdir, target_is_directory=True)
        dangling_target = self.root / "dangling target"
        (zdotdir / ".zprofile").symlink_to(dangling_target)
        for target in (
            zdotdir / ".zshrc",
            alias_dir / ".zshrc",
            dangling_target,
            self.home / ".oh-my-zsh",
        ):
            with self.subTest(target=target):
                result = self.run_release("--prepare", target, reuse_omz=False)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("preparation directory conflicts", result.stderr)
                self.assertFalse(target.exists())
                self.assertFalse(self.trace.exists())
        self.assert_original_rc()

    def test_ubuntu_without_any_dependencies_reaches_ready_with_default_eza(self):
        self.linux()
        result = self.run_release("--prepare", self.stage, reuse_omz=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        handoff = self.stage / "result"
        self.assertEqual((handoff / "status").read_text(), "ready\n")
        self.assertEqual((handoff / "listing").read_text(), "eza\n")
        self.assertEqual((handoff / "omz.state").read_text(), "staged\n")
        self.assertEqual((handoff / "omz.commit").read_text().strip(), PIN)
        for dependency in ("git", "zsh", "eza"):
            self.assertTrue((handoff / f"{dependency}.path").is_file())
            self.assertIn(f"install -y --no-install-recommends {dependency}", self.trace.read_text())
        self.assert_original_rc()

    def test_rejects_startup_file_with_dangling_intermediate_link(self):
        self.linux()
        zdotdir = self.home / "zsh-config"
        zdotdir.mkdir()
        self.env["ZDOTDIR"] = str(zdotdir)
        target = self.home / "stage"
        (zdotdir / "alias").symlink_to(target, target_is_directory=True)
        rc = zdotdir / ".zshrc"
        rc.symlink_to("alias/result")
        result = self.run_release("--prepare", target, reuse_omz=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("cannot resolve protected path", result.stderr)
        self.assertFalse(target.exists())
        self.assertEqual(rc.readlink(), Path("alias/result"))
        self.assertFalse(self.trace.exists())

    def test_prepares_exact_assets_and_reuses_existing_dependencies(self):
        self.deps()
        result = self.run_release("--prepare", self.stage)
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in ("themes/FHCompact.zsh-theme", "setup-ls-style-modular.zsh"):
            self.assertEqual((self.stage / "assets" / name).read_bytes(), (ROOT / name).read_bytes())
        self.assertEqual((self.stage / "result/status").read_text(), "ready\n")
        self.assertEqual((self.stage / "result/omz.state").read_text(), "reused\n")
        self.assertEqual((self.stage / "result/eza.path").read_text().strip(), str(self.bin / "eza"))
        self.assertFalse(self.trace.exists())
        duplicate = self.run_release("--prepare", self.stage)
        self.assertNotEqual(duplicate.returncode, 0)
        self.assert_original_rc()

    def test_linux_can_prepare_without_git_and_zsh_with_explicit_ls_fallback(self):
        self.linux()
        (self.bin / "ls").symlink_to(shutil.which("ls"))
        result = self.run_release("--prepare", self.stage, "--use-system-ls")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.stage / "result/listing").read_text(), "system-ls\n")
        self.assertTrue((self.stage / "result/git.path").exists())
        self.assertTrue((self.stage / "result/zsh.path").exists())
        self.assertNotIn("install -y --no-install-recommends eza", self.trace.read_text())
        self.assert_original_rc()

    def test_apt_missing_candidate_denied_elevation_and_partial_install(self):
        for case, error in (
            ("missing", "no candidate in configured apt sources: git"),
            ("denied", "apt update failed or elevation was denied"),
            ("partial", "apt install failed or elevation was denied: zsh"),
        ):
            with self.subTest(case=case):
                self.linux(candidate="(none)" if case == "missing" else "1.0",
                           fail_install="zsh" if case == "partial" else "")
                if case == "denied":
                    self.fake("sudo", "exit 1")
                stage = self.root / case
                result = self.run_release("--prepare", stage)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(error, result.stderr)
                self.assertFalse((stage / "result/status").exists())
                if case == "partial":
                    self.assertIn(f"git currently resolves to: {self.bin / 'git'}", result.stderr)
                self.assert_original_rc()

    def test_pinned_omz_staging_and_fetch_failure(self):
        for case in ("broken", "ready"):
            with self.subTest(case=case):
                self.deps()
                self.fake("git", f'''
case "$1" in
    --version) echo git 1.0 ;;
    init) mkdir "$3" ;;
    -C)
        if [ "$3" = fetch ]; then
            echo "$*" >> "$TRACE"
            [ "{case}" = ready ]
        elif [ "$3" = rev-parse ]; then
            echo "$MOCK_PIN"
        else
            echo '# staged' > "$2/oh-my-zsh.sh"
        fi
        ;;
esac
''')
                stage = self.root / case
                result = self.run_release("--prepare", stage, reuse_omz=False)
                self.assertIn(f"https://github.com/ohmyzsh/ohmyzsh.git {PIN}", self.trace.read_text())
                self.assertFalse((self.home / ".oh-my-zsh").exists())
                self.assertEqual((stage / "result/status").exists(), case == "ready")
                if case == "ready":
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual((stage / "result/omz.state").read_text(), "staged\n")
                    self.assertEqual((stage / "result/omz.commit").read_text().strip(), PIN)
                else:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("cannot download pinned Oh My Zsh revision", result.stderr)
                self.assert_original_rc()

    def test_rejects_unsupported_cpu_missing_homebrew_and_inadequate_eza(self):
        self.host("Darwin", "mips")
        bad_cpu = self.run_release("--prepare", self.stage)
        self.assertIn("unsupported platform or architecture", bad_cpu.stderr)
        self.assertFalse(self.stage.exists())
        self.host("Darwin", "arm64")
        no_brew = self.run_release("--prepare", self.stage)
        self.assertIn("Homebrew is required", no_brew.stderr)
        self.assertFalse(self.stage.exists())
        self.deps(eza_help="--tree")
        old_eza = self.run_release("--prepare", self.stage)
        self.assertIn("eza lacks --group-directories-first", old_eza.stderr)
        self.assertFalse((self.stage / "result/status").exists())
        self.assert_original_rc()


if __name__ == "__main__":
    unittest.main()
