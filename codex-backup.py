#!/usr/bin/env python3

import argparse
import datetime as dt
import fnmatch
import hashlib
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
from contextlib import closing
from pathlib import Path, PurePosixPath


FORMAT_VERSION = 1
ARCHIVE_DIRECTORIES = ("sessions", "archived_sessions")
COPY_PATHS = (
    "attachments", "generated_images", "memories", "history.jsonl",
    "session_index.jsonl", "AGENTS.md", "config.toml", "rules", "skills",
    "automations", ".codex-global-state.json", ".codex-global-state.json.bak",
    "external_agent_session_imports.json",
)
OPTIONAL_PATHS = ("ambient-suggestions", "shell_snapshots")
ROOT_DATABASES = ("goals_1.sqlite", "memories_1.sqlite", "state_5.sqlite")
SQLITE_DATABASES = (
    "sqlite/codex-dev.db", "sqlite/goals_1.sqlite",
    "sqlite/memories_1.sqlite", "sqlite/state_5.sqlite",
)
KNOWN_EXCLUDED_TOP_LEVEL = {
    "auth.json", "logs_2.sqlite", "logs_2.sqlite-wal", "logs_2.sqlite-shm",
    ".tmp", "tmp", "cache", "plugins", "computer-use", "browser",
    "process_manager", "node_repl", "log", "vendor_imports", "models_cache.json",
    "version.json", "chrome-native-hosts-v2.json", "installation_id",
    ".app-server-state-reconciled-v1", ".personality_migration", "pets",
    "visualizations",
}
FORBIDDEN_PATTERNS = ("auth.json", "logs_2.sqlite*")


class BackupError(RuntimeError):
    pass


def default_backup_path() -> Path:
    return Path.home() / ".codex_backup" / f".codex.bak.{dt.date.today():%Y%m%d}"


def normalize_path(value: str) -> Path:
    if not value or not value.strip():
        raise BackupError("路径不能为空")
    return Path(value).expanduser().resolve(strict=False)


def guard_paths(source: Path, target: Path, source_must_exist: bool = True) -> None:
    home = Path.home().resolve()
    for label, path in (("source", source), ("target", target)):
        if path in (Path("/"), home):
            raise BackupError(f"拒绝危险 {label} 路径: {path}")
    if source_must_exist and (not source.exists() or not source.is_dir()):
        raise BackupError(f"source 不存在或不是目录: {source}")
    if target.exists() or target.is_symlink():
        raise BackupError(f"目标已存在，拒绝覆盖: {target}")
    if source == target or source in target.parents or target in source.parents:
        raise BackupError("source 和 target 不得相同或互相包含")


def run(args: list[str], stdout=subprocess.PIPE, env: dict | None = None) -> subprocess.CompletedProcess:
    process_env = os.environ.copy()
    if env:
        process_env.update(env)
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=stdout,
                            stderr=subprocess.PIPE, text=True, env=process_env)
    if result.returncode:
        detail = result.stderr.strip() or f"exit {result.returncode}"
        raise BackupError(f"命令失败 {args[0]}: {detail}")
    return result


def codex_processes() -> list[str]:
    result = run(["/bin/ps", "-axo", "pid=,comm=,args="])
    matches = []
    own_pid = os.getpid()
    for line in result.stdout.splitlines():
        fields = line.strip().split(None, 1)
        if not fields:
            continue
        try:
            pid = int(fields[0])
        except ValueError:
            continue
        lower = line.lower()
        if pid != own_pid and ("/codex.app/" in lower or "codex app" in lower):
            matches.append(line.strip())
    return matches


def require_codex_stopped(skip: bool) -> None:
    if skip:
        return
    matches = codex_processes()
    if matches:
        raise BackupError("检测到 Codex 仍在运行，请完全退出后重试:\n" + "\n".join(matches))


def logical_size(path: Path) -> int:
    if path.is_symlink() or path.is_file():
        return path.lstat().st_size
    total = 0
    for root, dirs, files in os.walk(path, followlinks=False):
        dirs[:] = [d for d in dirs if not (Path(root) / d).is_symlink()]
        for name in files:
            total += (Path(root) / name).lstat().st_size
    return total


def database_group(path: str) -> tuple[str, ...]:
    return (path, path + "-wal", path + "-shm")


def selected_paths(include_shell_snapshots: bool) -> list[str]:
    paths = list(COPY_PATHS) + list(ROOT_DATABASES)
    paths += [item for db in SQLITE_DATABASES for item in database_group(db)]
    paths += [item for db in ROOT_DATABASES for item in (db + "-wal", db + "-shm")]
    paths += [p for p in OPTIONAL_PATHS if p != "shell_snapshots" or include_shell_snapshots]
    return paths


def inventory(source: Path, include_shell_snapshots: bool) -> dict:
    included, missing = [], []
    for rel in list(ARCHIVE_DIRECTORIES) + selected_paths(include_shell_snapshots):
        path = source / rel
        if path.exists() or path.is_symlink():
            included.append({"path": rel, "size": logical_size(path)})
        else:
            missing.append(rel)
    if not (source / "sessions").is_dir():
        raise BackupError("核心目录缺失: sessions/")
    policy_paths = list(ARCHIVE_DIRECTORIES) + list(COPY_PATHS) + list(OPTIONAL_PATHS)
    policy_paths += [item for db in ROOT_DATABASES + SQLITE_DATABASES for item in database_group(db)]
    known = {p.split("/", 1)[0] for p in policy_paths}
    known |= KNOWN_EXCLUDED_TOP_LEVEL
    unknown = sorted(p.name for p in source.iterdir() if p.name not in known)
    return {"included": included, "missing": sorted(missing), "unknown": unknown}


def ensure_space(source: Path, target: Path, report: dict) -> int:
    raw = sum(item["size"] for item in report["included"])
    margin = max(raw // 10, 256 * 1024 * 1024)
    required = raw + margin
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(target.parent, 0o700)
    free = shutil.disk_usage(target.parent).free
    if free < required:
        raise BackupError(f"空间不足: 需要约 {required} bytes，可用 {free} bytes")
    return required


def copy_path(source: Path, staging_data: Path, rel: str) -> None:
    src, dst = source / rel, staging_data / rel
    if not (src.exists() or src.is_symlink()):
        return
    dst.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if sys.platform == "darwin" and Path("/usr/bin/ditto").exists():
        run(["/usr/bin/ditto", "--rsrc", "--extattr", "--acl", str(src), str(dst)])
    elif src.is_dir() and not src.is_symlink():
        shutil.copytree(src, dst, symlinks=True)
    else:
        shutil.copy2(src, dst, follow_symlinks=False)


def validate_member(name: str, expected: str) -> None:
    path = PurePosixPath(name)
    if path.is_absolute() or ".." in path.parts:
        raise BackupError(f"归档包含不安全路径: {name}")
    if not path.parts or path.parts[0] != expected:
        raise BackupError(f"归档成员不在 {expected}/ 下: {name}")


def verify_archive(path: Path, expected: str) -> None:
    try:
        with tarfile.open(path, "r:gz") as archive:
            for member in archive.getmembers():
                validate_member(member.name, expected)
                if member.isdev() or member.isfifo():
                    raise BackupError(f"归档包含特殊文件: {member.name}")
    except (tarfile.TarError, OSError) as exc:
        raise BackupError(f"归档校验失败 {path}: {exc}") from exc


def verify_sqlite(path: Path) -> None:
    try:
        uri = f"{path.as_uri()}?mode=ro"
        with closing(sqlite3.connect(uri, uri=True)) as db:
            row = db.execute("PRAGMA quick_check").fetchone()
        if not row or row[0] != "ok":
            raise BackupError(f"SQLite quick_check 失败: {path}: {row}")
    except sqlite3.Error as exc:
        raise BackupError(f"SQLite 无法只读校验: {path}: {exc}") from exc


def forbidden_files(root: Path) -> list[str]:
    found = []
    for path in root.rglob("*"):
        if any(fnmatch.fnmatch(path.name, pattern) for pattern in FORBIDDEN_PATTERNS):
            found.append(path.relative_to(root).as_posix())
    return sorted(found)


def regular_files(root: Path) -> list[Path]:
    return sorted((p for p in root.rglob("*") if p.is_file() and not p.is_symlink()),
                  key=lambda p: p.relative_to(root).as_posix())


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(block)
    return value.hexdigest()


def write_checksums(root: Path) -> list[dict]:
    excluded = {"manifest/checksums.json", "manifest/checksums.sha256"}
    entries = [{"path": p.relative_to(root).as_posix(), "sha256": digest(p)}
               for p in regular_files(root) if p.relative_to(root).as_posix() not in excluded]
    (root / "manifest/checksums.json").write_text(json.dumps(entries, indent=2) + "\n")
    lines = [f"{item['sha256']}  {item['path']}" for item in entries if "\n" not in item["path"]]
    (root / "manifest/checksums.sha256").write_text("\n".join(lines) + "\n")
    return entries


def verify_checksums(root: Path) -> None:
    path = root / "manifest/checksums.json"
    try:
        entries = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise BackupError(f"无法读取 checksum manifest: {exc}") from exc
    expected = set()
    for item in entries:
        if not isinstance(item, dict) or not isinstance(item.get("path"), str) or not isinstance(item.get("sha256"), str):
            raise BackupError("checksum manifest 包含无效条目")
        relative = PurePosixPath(item["path"])
        if relative.is_absolute() or ".." in relative.parts or item["path"] in expected:
            raise BackupError(f"checksum manifest 包含不安全或重复路径: {item['path']}")
        expected.add(item["path"])
        candidate = root / item["path"]
        if not candidate.is_file() or digest(candidate) != item["sha256"]:
            raise BackupError(f"checksum 不一致: {item['path']}")
    excluded = {"manifest/checksums.json", "manifest/checksums.sha256"}
    actual = {p.relative_to(root).as_posix() for p in regular_files(root)} - excluded
    extra = sorted(actual - expected)
    missing = sorted(expected - actual)
    if extra or missing:
        details = []
        if extra:
            details.append("未登记文件: " + ", ".join(extra))
        if missing:
            details.append("缺失文件: " + ", ".join(missing))
        raise BackupError("checksum 文件集合不一致；" + "；".join(details))


def write_inventory(source: Path, destination: Path) -> None:
    lines = []
    for path in sorted(source.rglob("*"), key=lambda p: p.relative_to(source).as_posix()):
        info = path.lstat()
        kind = "symlink" if path.is_symlink() else "directory" if path.is_dir() else "file"
        lines.append(f"{kind}\t{info.st_size}\t{path.relative_to(source).as_posix()}")
    destination.write_text("\n".join(lines) + "\n")


def verify_backup(root: Path) -> dict:
    if not root.is_dir():
        raise BackupError(f"backup 不存在或不是目录: {root}")
    metadata_path = root / "manifest/backup-metadata.json"
    try:
        metadata = json.loads(metadata_path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise BackupError(f"无法读取 backup metadata: {exc}") from exc
    if metadata.get("format_version") != FORMAT_VERSION or metadata.get("status") != "complete":
        raise BackupError("backup manifest 版本或状态无效")
    verify_checksums(root)
    for directory in ARCHIVE_DIRECTORIES:
        verify_archive(root / "archives" / f"{directory}.tar.gz", directory)
    found = forbidden_files(root)
    if found:
        raise BackupError("备份中发现禁止项: " + ", ".join(found))
    for path in (root / "data").rglob("*.sqlite"):
        # SQLite can create or update SHM even when the database is opened read-only.
        try:
            with tempfile.TemporaryDirectory(prefix="codex-backup-verify-") as tmp:
                copy = Path(tmp) / path.name
                shutil.copyfile(path, copy)
                wal = path.with_name(path.name + "-wal")
                if wal.is_file():
                    shutil.copyfile(wal, copy.with_name(copy.name + "-wal"))
                verify_sqlite(copy)
        except (OSError, BackupError) as exc:
            raise BackupError(f"SQLite 校验失败: {path.relative_to(root)}: {exc}") from exc
    return metadata


def backup(args: argparse.Namespace) -> None:
    target_path = default_backup_path() if args.target is None else Path(args.target).expanduser()
    if target_path.is_symlink():
        raise BackupError(f"目标是符号链接，拒绝使用: {target_path}")
    target = normalize_path(str(target_path) if args.target is None else args.target)
    if args.target is None and target.exists():
        print("当天备份已存在，开始校验", flush=True)
        report_verification(target)
        return

    source = normalize_path(args.source)
    staging = Path(str(target) + f".partial.{os.getpid()}")
    print("开始 Codex 备份检查")
    print(f"  source:  {source}")
    print(f"  target:  {target}")
    print(f"  staging: {staging}")
    if args.dry_run:
        print("  mode:    dry-run（不会创建文件）")
    guard_paths(source, target)
    if staging.exists() or staging.is_symlink():
        raise BackupError(f"staging 已存在: {staging}")
    require_codex_stopped(args.skip_process_check)
    report = inventory(source, args.include_shell_snapshots)
    raw = sum(item["size"] for item in report["included"])
    required = raw + max(raw // 10, 256 * 1024 * 1024)
    if args.dry_run:
        print(json.dumps({"source": str(source), "target": str(target), "staging": str(staging),
                          "included": report["included"], "missing": report["missing"],
                          "unknown": report["unknown"], "worst_case_bytes": required}, indent=2))
        return
    ensure_space(source, target, report)
    staging.mkdir(mode=0o700)
    try:
        for subdir in ("manifest", "archives", "data"):
            (staging / subdir).mkdir(mode=0o700)
        for directory in ARCHIVE_DIRECTORIES:
            run(["/usr/bin/tar", "-C", str(source), "-czf",
                 str(staging / "archives" / f"{directory}.tar.gz"), directory],
                env={"COPYFILE_DISABLE": "1", "GZIP": f"-{args.compression_level}"})
        for rel in selected_paths(args.include_shell_snapshots):
            copy_path(source, staging / "data", rel)
        for directory in ARCHIVE_DIRECTORIES:
            verify_archive(staging / "archives" / f"{directory}.tar.gz", directory)
        for path in (staging / "data").rglob("*.sqlite"):
            verify_sqlite(path)
        found = forbidden_files(staging)
        if found:
            raise BackupError("staging 中发现禁止项: " + ", ".join(found))
        write_inventory(source, staging / "manifest/source-inventory.txt")
        metadata = {
            "format_version": FORMAT_VERSION, "status": "building",
            "created_at": dt.datetime.now().astimezone().isoformat(),
            "source": str(source), "target": str(target), "codex_was_running": False,
            "compression": {"algorithm": "gzip", "level": args.compression_level},
            "included_paths": [item["path"] for item in report["included"]],
            "missing_optional_paths": report["missing"],
            "unknown_source_paths": report["unknown"],
            "excluded_sensitive_paths": ["auth.json"],
            "excluded_diagnostic_paths": ["logs_2.sqlite*", "sqlite/logs_2.sqlite*"],
            "verification": {"checksums_verified": True, "archives_verified": True,
                             "sqlite_quick_check_passed": True},
        }
        metadata["status"] = "complete"
        (staging / "manifest/backup-metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
        write_checksums(staging)
        verify_checksums(staging)
        if target.exists():
            raise BackupError(f"完成前发现 target 已存在: {target}")
        os.replace(staging, target)
        print(f"备份完成: {target}")
    except Exception:
        print(f"备份失败；staging 保留用于诊断: {staging}", file=sys.stderr)
        raise


def safe_extract(archive_path: Path, destination: Path, expected: str) -> None:
    with tarfile.open(archive_path, "r:gz") as archive:
        members = archive.getmembers()
        for member in members:
            validate_member(member.name, expected)
            if member.isdev() or member.isfifo():
                raise BackupError(f"归档包含特殊文件: {member.name}")
        archive.extractall(destination, members=members, filter="data")


def restore(args: argparse.Namespace) -> None:
    backup_root, destination = normalize_path(args.backup), normalize_path(args.destination)
    staging = Path(str(destination) + f".partial.{os.getpid()}")
    print("开始 Codex 隔离恢复")
    print(f"  backup:     {backup_root}")
    print(f"  destination:{destination}")
    print("  现有 ~/.codex 不会被覆盖或移动")
    guard_paths(backup_root, destination)
    if staging.exists() or staging.is_symlink():
        raise BackupError(f"staging 已存在: {staging}")
    verify_backup(backup_root)
    destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(destination.parent, 0o700)
    staging.mkdir(mode=0o700)
    try:
        data = backup_root / "data"
        for item in data.iterdir():
            copy_path(data, staging, item.name)
        for directory in ARCHIVE_DIRECTORIES:
            safe_extract(backup_root / "archives" / f"{directory}.tar.gz", staging, directory)
        found = forbidden_files(staging)
        if found:
            raise BackupError("恢复目录中发现禁止项: " + ", ".join(found))
        for path in staging.rglob("*.sqlite"):
            verify_sqlite(path)
        os.replace(staging, destination)
        print(f"恢复完成: {destination}")
        print("现有 ~/.codex 未被修改。请先检查恢复目录；环境切换需另行明确确认。")
    except Exception:
        print(f"恢复失败；staging 保留用于诊断: {staging}", file=sys.stderr)
        raise


def report_verification(root: Path) -> None:
    print("开始校验 Codex 备份")
    print(f"  backup: {root}", flush=True)
    verify_backup(root)
    print("备份校验通过")


def verify_command(args: argparse.Namespace) -> None:
    report_verification(normalize_path(args.backup))


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Codex 本地环境白名单备份与安全恢复")
    sub = parser.add_subparsers(dest="command", required=True)
    backup_parser = sub.add_parser("backup", help="创建白名单备份")
    backup_parser.add_argument("--source", default=str(Path.home() / ".codex"))
    backup_parser.add_argument("--target", help="指定新备份路径。省略时使用当天目录，若已存在则直接校验。")
    backup_parser.add_argument("--dry-run", action="store_true")
    backup_parser.add_argument("--compression-level", type=int, choices=range(1, 10), default=6)
    backup_parser.add_argument("--include-shell-snapshots", action=argparse.BooleanOptionalAction, default=True)
    backup_parser.add_argument("--skip-process-check", action="store_true", help=argparse.SUPPRESS)
    backup_parser.set_defaults(handler=backup)
    verify_parser = sub.add_parser("verify", help="完整校验已有备份")
    verify_parser.add_argument("--backup", required=True)
    verify_parser.set_defaults(handler=verify_command)
    restore_parser = sub.add_parser("restore", help="恢复到新的隔离目录")
    restore_parser.add_argument("--backup", required=True)
    restore_parser.add_argument("--destination", default=str(Path.home() / ".codex_backup" / f".codex.restored.{dt.date.today():%Y%m%d}"))
    restore_parser.set_defaults(handler=restore)
    return parser


def main() -> int:
    try:
        parser = build_parser()
        if len(sys.argv) == 1:
            parser.print_help()
            return 0
        args = parser.parse_args()
        args.handler(args)
        return 0
    except BackupError as exc:
        print(f"错误: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
