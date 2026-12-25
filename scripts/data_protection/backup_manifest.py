#!/usr/bin/env python3
"""Create and verify a SHA-256 manifest for an already-created backup folder.

This utility does not connect to Supabase, create backups, delete files, or
change application/database state. Run it only against a local backup copy.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath
from typing import Any

MANIFEST_VERSION = 1
DEFAULT_MANIFEST = "backup-manifest.json"
CHUNK_SIZE = 1024 * 1024


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(CHUNK_SIZE):
            digest.update(chunk)
    return digest.hexdigest()


def _safe_relative_path(root: Path, path: Path) -> str:
    relative = path.relative_to(root).as_posix()
    parsed = PurePosixPath(relative)
    if parsed.is_absolute() or ".." in parsed.parts:
        raise ValueError(f"Unsafe relative path in backup: {relative}")
    return relative


def build_manifest(root: Path, manifest_name: str = DEFAULT_MANIFEST) -> dict[str, Any]:
    root = root.resolve(strict=True)
    if not root.is_dir():
        raise ValueError("Backup root must be a directory")

    entries: list[dict[str, Any]] = []
    for current, dirs, files in os.walk(root, followlinks=False):
        current_path = Path(current)
        for dirname in list(dirs):
            candidate = current_path / dirname
            if candidate.is_symlink():
                raise ValueError(f"Symlink directory is not allowed: {candidate}")
        for filename in files:
            candidate = current_path / filename
            if candidate.is_symlink():
                raise ValueError(f"Symlink file is not allowed: {candidate}")
            relative = _safe_relative_path(root, candidate)
            if relative == manifest_name:
                continue
            if not candidate.is_file():
                raise ValueError(f"Unsupported filesystem entry: {candidate}")
            entries.append({
                "path": relative,
                "size_bytes": candidate.stat().st_size,
                "sha256": sha256_file(candidate),
            })

    entries.sort(key=lambda item: item["path"])
    return {
        "manifest_version": MANIFEST_VERSION,
        "created_at_utc": datetime.now(timezone.utc).isoformat(),
        "algorithm": "SHA-256",
        "file_count": len(entries),
        "total_size_bytes": sum(item["size_bytes"] for item in entries),
        "files": entries,
    }


def write_manifest(root: Path, manifest_path: Path) -> dict[str, Any]:
    root = root.resolve(strict=True)
    manifest_path = manifest_path.resolve()
    try:
        manifest_path.relative_to(root)
    except ValueError as exc:
        raise ValueError("Manifest must be written inside the backup root") from exc

    manifest = build_manifest(root, manifest_path.relative_to(root).as_posix())
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary_name = tempfile.mkstemp(prefix=".manifest-", suffix=".tmp", dir=manifest_path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as stream:
            json.dump(manifest, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary_name, manifest_path)
    except Exception:
        try:
            os.unlink(temporary_name)
        except FileNotFoundError:
            pass
        raise
    return manifest


def verify_manifest(root: Path, manifest_path: Path) -> list[str]:
    root = root.resolve(strict=True)
    manifest_path = manifest_path.resolve(strict=True)
    try:
        manifest_relative = manifest_path.relative_to(root).as_posix()
    except ValueError as exc:
        raise ValueError("Manifest must be located inside the backup root") from exc

    with manifest_path.open("r", encoding="utf-8") as stream:
        manifest = json.load(stream)
    if manifest.get("manifest_version") != MANIFEST_VERSION:
        raise ValueError("Unsupported manifest version")
    if manifest.get("algorithm") != "SHA-256":
        raise ValueError("Unsupported checksum algorithm")
    listed = manifest.get("files")
    if not isinstance(listed, list):
        raise ValueError("Manifest files field is invalid")

    errors: list[str] = []
    expected: set[str] = set()
    for item in listed:
        relative = item.get("path") if isinstance(item, dict) else None
        if not isinstance(relative, str):
            errors.append("Invalid path entry in manifest")
            continue
        parsed = PurePosixPath(relative)
        if parsed.is_absolute() or ".." in parsed.parts or relative in ("", "."):
            errors.append(f"Unsafe path in manifest: {relative}")
            continue
        if relative in expected or relative == manifest_relative:
            errors.append(f"Duplicate or reserved path in manifest: {relative}")
            continue
        expected.add(relative)
        target = root.joinpath(*parsed.parts)
        try:
            resolved = target.resolve(strict=True)
            resolved.relative_to(root)
        except (FileNotFoundError, ValueError):
            errors.append(f"Missing or escaping file: {relative}")
            continue
        if target.is_symlink() or not target.is_file():
            errors.append(f"Not a regular file: {relative}")
            continue
        if target.stat().st_size != item.get("size_bytes"):
            errors.append(f"Size mismatch: {relative}")
            continue
        if sha256_file(target) != item.get("sha256"):
            errors.append(f"Checksum mismatch: {relative}")

    actual: set[str] = set()
    for current, dirs, files in os.walk(root, followlinks=False):
        current_path = Path(current)
        for dirname in list(dirs):
            if (current_path / dirname).is_symlink():
                errors.append(f"Unexpected symlink directory: {current_path / dirname}")
                dirs.remove(dirname)
        for filename in files:
            path = current_path / filename
            if path.is_symlink():
                errors.append(f"Unexpected symlink file: {path}")
                continue
            relative = _safe_relative_path(root, path)
            if relative != manifest_relative:
                actual.add(relative)
    for relative in sorted(actual - expected):
        errors.append(f"Unlisted file: {relative}")
    for relative in sorted(expected - actual):
        errors.append(f"Missing file: {relative}")
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    create_parser = subparsers.add_parser("create", help="Create a SHA-256 manifest")
    create_parser.add_argument("root", type=Path, help="Local backup directory")
    create_parser.add_argument("--manifest", default=DEFAULT_MANIFEST)
    verify_parser = subparsers.add_parser("verify", help="Verify all files against a manifest")
    verify_parser.add_argument("root", type=Path, help="Local backup directory")
    verify_parser.add_argument("--manifest", default=DEFAULT_MANIFEST)
    args = parser.parse_args(argv)

    try:
        manifest_path = args.root / args.manifest
        if args.command == "create":
            result = write_manifest(args.root, manifest_path)
            print(f"Manifest created: {manifest_path}")
            print(f"Files: {result['file_count']}; bytes: {result['total_size_bytes']}")
            return 0
        errors = verify_manifest(args.root, manifest_path)
        if errors:
            for error in errors:
                print(f"FAIL: {error}", file=sys.stderr)
            return 1
        print("PASS: all files, sizes, and SHA-256 checksums match the manifest")
        return 0
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
