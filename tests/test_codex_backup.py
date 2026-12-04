import importlib.util
import json
import os
import sqlite3
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock


SCRIPT = Path(__file__).parents[1] / "codex-backup.py"
spec = importlib.util.spec_from_file_location("codex_backup", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class CodexBackupTests(unittest.TestCase):
    def make_source(self, root: Path) -> Path:
        source = root / "source with spaces"
        (source / "sessions").mkdir(parents=True)
        (source / "archived_sessions").mkdir()
        (source / "sessions" / "special $ file.jsonl").write_text("session\n")
        (source / "archived_sessions" / "old.jsonl").write_text("old\n")
        (source / "rules").mkdir()
        (source / "rules" / "default.rules").write_text("rule\n")
        (source / "auth.json").write_text("secret")
        (source / "logs_2.sqlite").write_text("diagnostic")
        (source / "sqlite").mkdir()
        (source / "sqlite" / "logs_2.sqlite-wal").write_text("diagnostic")
        db = sqlite3.connect(source / "state_5.sqlite")
        try:
            db.execute("create table state(value text)")
            db.execute("insert into state values ('ok')")
            db.commit()
        finally:
            db.close()
        (source / "state_5.sqlite-wal").touch()
        (source / "state_5.sqlite-shm").touch()
        (source / "unknown-new-path").mkdir()
        return source

    def invoke(self, *args, env=None):
        return subprocess.run([str(SCRIPT), *map(str, args)], text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)

    def test_backup_verify_restore(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            backup = root / "backup target"
            restored = root / "restored target"
            result = self.invoke("backup", "--source", source, "--target", backup,
                                 "--skip-process-check")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((backup / "data/auth.json").exists())
            self.assertFalse(module.forbidden_files(backup))
            with module.tarfile.open(backup / "archives/sessions.tar.gz", "r:gz") as archive:
                self.assertFalse(any(Path(member.name).name.startswith("._")
                                     for member in archive.getmembers()))
            metadata = json.loads((backup / "manifest/backup-metadata.json").read_text())
            self.assertIn("unknown-new-path", metadata["unknown_source_paths"])
            self.assertNotIn("state_5.sqlite-wal", metadata["unknown_source_paths"])
            self.assertNotIn("state_5.sqlite-shm", metadata["unknown_source_paths"])
            self.assertEqual(self.invoke("verify", "--backup", backup).returncode, 0)
            result = self.invoke("restore", "--backup", backup, "--destination", restored)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((restored / "sessions/special $ file.jsonl").read_text(), "session\n")
            self.assertTrue((restored / "state_5.sqlite").is_file())

    def test_existing_target_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            target = root / "existing"
            target.mkdir()
            result = self.invoke("backup", "--source", source, "--target", target,
                                 "--skip-process-check")
            self.assertNotEqual(result.returncode, 0)

    def test_default_backup_verifies_existing_backup_without_changing_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            env = {**os.environ, "HOME": tmp}
            backup = root / ".codex_backup" / f".codex.bak.{module.dt.date.today():%Y%m%d}"
            result = self.invoke("backup", "--source", source, "--skip-process-check", env=env)
            self.assertEqual(result.returncode, 0, result.stderr)

            database = backup / "data/state_5.sqlite"
            with module.closing(sqlite3.connect(database)) as db:
                self.assertEqual(db.execute("PRAGMA journal_mode=WAL").fetchone()[0], "wal")
            for suffix in ("-wal", "-shm"):
                database.with_name(database.name + suffix).unlink(missing_ok=True)
            module.write_checksums(backup)
            original_files = {path: module.digest(path) for path in module.regular_files(backup)}

            for options in ((), ("--dry-run",)):
                result = self.invoke("backup", *options, env=env)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("当天备份已存在", result.stdout)
                self.assertIn("备份校验通过", result.stdout)
                self.assertEqual(original_files, {path: module.digest(path) for path in module.regular_files(backup)})
            self.assertEqual(list(backup.parent.iterdir()), [backup])

            damaged = backup / "data/rules/default.rules"
            damaged.write_text("tampered")
            result = self.invoke("backup", env=env)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("checksum 不一致", result.stderr)
            self.assertEqual(damaged.read_text(), "tampered")

    def test_dry_run_writes_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            target = root / "never-created"
            result = self.invoke("backup", "--source", source, "--target", target,
                                 "--dry-run", "--skip-process-check")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(target.exists())

    def test_checksum_tampering_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            backup = root / "backup"
            self.assertEqual(self.invoke("backup", "--source", source, "--target", backup,
                                         "--skip-process-check").returncode, 0)
            (backup / "data/rules/default.rules").write_text("tampered")
            self.assertNotEqual(self.invoke("verify", "--backup", backup).returncode, 0)

    def test_unlisted_file_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            backup = root / "backup"
            self.assertEqual(self.invoke("backup", "--source", source, "--target", backup,
                                         "--skip-process-check").returncode, 0)
            (backup / "data/unlisted.txt").write_text("unexpected")
            result = self.invoke("verify", "--backup", backup)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("未登记文件", result.stderr)

    def test_truncated_archive_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            backup = root / "backup"
            self.assertEqual(self.invoke("backup", "--source", source, "--target", backup,
                                         "--skip-process-check").returncode, 0)
            archive = backup / "archives/sessions.tar.gz"
            archive.write_bytes(archive.read_bytes()[:32])
            self.assertNotEqual(self.invoke("verify", "--backup", backup).returncode, 0)

    def test_corrupt_sqlite_is_rejected_when_checksums_are_valid(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            backup = root / "backup"
            self.assertEqual(self.invoke("backup", "--source", source, "--target", backup,
                                         "--skip-process-check").returncode, 0)
            database = backup / "data/state_5.sqlite"
            database.write_bytes(b"not a sqlite database")
            module.write_checksums(backup)
            result = self.invoke("verify", "--backup", backup)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("SQLite", result.stderr)

    def test_existing_restore_destination_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            backup = root / "backup"
            destination = root / "existing"
            backup.mkdir()
            destination.mkdir()
            result = self.invoke("restore", "--backup", backup, "--destination", destination)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("拒绝覆盖", result.stderr)

    def test_existing_staging_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            target = root / "backup"
            staging = Path(str(target) + ".partial.123")
            staging.mkdir()
            original_pid = module.os.getpid
            module.os.getpid = lambda: 123
            try:
                args = module.argparse.Namespace(
                    source=str(source), target=str(target), dry_run=False,
                    include_shell_snapshots=True, skip_process_check=True,
                    compression_level=6,
                )
                with self.assertRaises(module.BackupError):
                    module.backup(args)
            finally:
                module.os.getpid = original_pid

    def test_insufficient_space_is_rejected_before_staging(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            target = root / "backup"
            args = module.argparse.Namespace(
                source=str(source), target=str(target), dry_run=False,
                include_shell_snapshots=True, skip_process_check=True,
                compression_level=6,
            )
            usage = module.shutil._ntuple_diskusage(total=100, used=100, free=0)
            with mock.patch.object(module.shutil, "disk_usage", return_value=usage):
                with self.assertRaisesRegex(module.BackupError, "空间不足"):
                    module.backup(args)
            self.assertFalse(target.exists())

    def test_copy_failure_does_not_create_final_target(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            target = root / "backup"
            args = module.argparse.Namespace(
                source=str(source), target=str(target), dry_run=False,
                include_shell_snapshots=True, skip_process_check=True,
                compression_level=6,
            )
            with mock.patch.object(module, "copy_path", side_effect=module.BackupError("injected copy failure")):
                with self.assertRaisesRegex(module.BackupError, "injected copy failure"):
                    module.backup(args)
            self.assertFalse(target.exists())
            self.assertTrue(Path(str(target) + f".partial.{module.os.getpid()}").is_dir())

    def test_archive_traversal_is_rejected(self):
        with self.assertRaises(module.BackupError):
            module.validate_member("sessions/../escape", "sessions")

    def test_no_arguments_prints_help(self):
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Codex 本地环境白名单备份与安全恢复", result.stdout)
        self.assertIn("backup", result.stdout)

    def test_commands_print_start_messages(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = self.make_source(root)
            result = self.invoke("backup", "--source", source, "--target", root / "backup",
                                 "--dry-run", "--skip-process-check")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("开始 Codex 备份检查", result.stdout)


if __name__ == "__main__":
    unittest.main()
