#!/usr/bin/env python3
"""
Repository hygiene, privacy, and workflow-security guardrail check.

Runs both locally (via git pre-commit / pre-push hooks) and in GitHub Actions CI.
Enforces:
  1. Allowlisted top-level dotfiles only (prevents accidental staging of editor/agent dotfiles).
  2. Banned extensions (Blender .blend, certs/profiles, private packages, raw photos/videos).
  3. Maximum file size limit (with explicit allowlist for verified template/demo assets).
  4. Text & binary scans for local home paths, personal emails, Xcode team IDs, and private keys/tokens.
  5. PNG chunk scan blocking embedded metadata (tEXt/zTXt/iTXt/eXIf).
  6. GitHub Actions workflow hardening audit (40-hex SHA pinning, no pull_request_target, no write-all).
  7. Optional out-of-repo personal denylist (local hooks only; never committed to the repo).
"""

from __future__ import annotations

import argparse
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]

ALLOWED_TOP_LEVEL_DOTFILES = {
    ".gitignore",
    ".gitattributes",
    ".github",
}

BANNED_EXTENSIONS = {
    ".blend",
    ".blend1",
    ".blend2",
    ".lppkg",
    ".p12",
    ".mobileprovision",
    ".cer",
    ".key",
    ".pem",
    ".jks",
    ".keystore",
    ".heic",
    ".heif",
    ".jpg",
    ".jpeg",
    ".raw",
    ".dng",
    ".mov",
    ".mp4",
    ".m4v",
    ".avi",
    ".xcuserstate",
}

BANNED_BASENAMES = {
    "Local.xcconfig",
    ".env",
    ".DS_Store",
}

ALLOWED_TEMPLATE_PREFIXES = (
    "Assets/Templates/",
    "Content/DemoPortrait/",
)

MAX_DEFAULT_BYTES = 2 * 1024 * 1024      # 2 MiB
MAX_ALLOWLIST_BYTES = 10 * 1024 * 1024   # 10 MiB

HOME_PATH_RE = re.compile(rb"(?:/home/[A-Za-z0-9._-]+/|/Users/[A-Za-z0-9._-]+/|C:\\\\Users\\\\[A-Za-z0-9._-]+\\\\)")
TEAM_ID_RE = re.compile(rb"DEVELOPMENT_TEAM\s*=\s*[A-Z0-9]{10}\b")
EMAIL_RE = re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
SECRET_KEY_RE = re.compile(rb"(?:-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----|gh[po]_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16})")

WORKFLOW_USES_RE = re.compile(r"^\s*-?\s*uses:\s*([^\s#]+)")
SHA_PIN_RE = re.compile(r"@[0-9a-f]{40}$")

PNG_SIG = b"\x89PNG\r\n\x1a\n"
PNG_FORBIDDEN_CHUNKS = {b"tEXt", b"zTXt", b"iTXt", b"eXIf"}

ALLOWED_EMAIL_SUFFIXES = (
    b"@users.noreply.github.com",
    b"@example.com",
    b"@example.org",
    b"@localhost",
)

SELF_PATH = "tools/hygiene/check_repo.py"


def git_files(mode: str) -> list[str]:
    if mode == "staged":
        cmd = ["git", "diff", "--cached", "--name-only", "--diff-filter=ACMR"]
    else:
        cmd = ["git", "ls-files"]
    out = subprocess.check_output(cmd, cwd=REPO_ROOT, text=True)
    return [line.strip() for line in out.splitlines() if line.strip()]


def load_local_denylist() -> list[bytes]:
    env_path = os.environ.get("LOOKING_GLASS_DENYLIST_PATH")
    candidates = [
        Path(env_path).expanduser() if env_path else Path.home() / ".config" / "looking-glass" / "pii-denylist.txt"
    ]
    terms: list[bytes] = []
    for path in candidates:
        if path.is_file():
            for raw in path.read_text(encoding="utf-8").splitlines():
                term = raw.strip()
                if term and not term.startswith("#"):
                    terms.append(term.lower().encode("utf-8"))
    return terms


def check_png_chunks(rel_path: str, data: bytes) -> list[str]:
    errors: list[str] = []
    if not data.startswith(PNG_SIG):
        return errors
    offset = 8
    while offset + 8 <= len(data):
        length = struct.unpack(">I", data[offset : offset + 4])[0]
        chunk_type = data[offset + 4 : offset + 8]
        if chunk_type in PNG_FORBIDDEN_CHUNKS:
            errors.append(f"{rel_path}: PNG contains forbidden metadata chunk '{chunk_type.decode('ascii')}' (strip metadata before committing)")
            break
        offset += 12 + length
        if chunk_type == b"IEND":
            break
    return errors


def check_workflow_security(rel_path: str, text: str) -> list[str]:
    errors: list[str] = []
    if "pull_request_target" in text:
        errors.append(f"{rel_path}: pull_request_target is forbidden in public workflows")
    if "write-all" in text:
        errors.append(f"{rel_path}: write-all permissions are forbidden in workflows")
    if not re.search(r"^permissions:\s*", text, re.MULTILINE):
        errors.append(f"{rel_path}: missing top-level permissions declaration")
    for lineno, line in enumerate(text.splitlines(), start=1):
        match = WORKFLOW_USES_RE.match(line)
        if not match:
            continue
        target = match.group(1).strip("'\"")
        if target.startswith("./"):
            continue
        if not SHA_PIN_RE.search(target):
            errors.append(f"{rel_path}:{lineno}: action '{target}' must be pinned to a full 40-char commit SHA")
    return errors


def check_file(rel_path: str, denylist: list[bytes]) -> list[str]:
    errors: list[str] = []
    p = Path(rel_path)
    abs_path = REPO_ROOT / p

    if not abs_path.exists() or abs_path.is_dir():
        return errors

    top = p.parts[0]
    if top.startswith(".") and top not in ALLOWED_TOP_LEVEL_DOTFILES:
        errors.append(f"{rel_path}: unapproved top-level dotfile/directory '{top}'")

    if p.name in BANNED_BASENAMES or p.name.startswith(".env."):
        errors.append(f"{rel_path}: banned filename '{p.name}'")

    ext = p.suffix.lower()
    if ext in BANNED_EXTENSIONS:
        errors.append(f"{rel_path}: banned extension '{ext}'")

    if "xcuserdata" in p.parts:
        errors.append(f"{rel_path}: Xcode user state must not be committed")

    size = abs_path.stat().st_size
    in_allowlist = any(rel_path.startswith(prefix) for prefix in ALLOWED_TEMPLATE_PREFIXES)
    limit = MAX_ALLOWLIST_BYTES if in_allowlist else MAX_DEFAULT_BYTES
    if size > limit:
        errors.append(f"{rel_path}: file size {size} bytes exceeds limit ({limit} bytes)")

    data = abs_path.read_bytes()

    if ext == ".png":
        errors.extend(check_png_chunks(rel_path, data))

    if rel_path.startswith(".github/workflows/") and ext in {".yml", ".yaml"}:
        errors.extend(check_workflow_security(rel_path, data.decode("utf-8", errors="replace")))

    if rel_path != SELF_PATH:
        if HOME_PATH_RE.search(data):
            errors.append(f"{rel_path}: contains local absolute home path (/home/... or /Users/...)")

        if TEAM_ID_RE.search(data):
            errors.append(f"{rel_path}: contains hardcoded Apple DEVELOPMENT_TEAM ID (move to untracked Local.xcconfig)")

        if SECRET_KEY_RE.search(data):
            errors.append(f"{rel_path}: contains private key or credential token pattern")

        for match in EMAIL_RE.finditer(data):
            email = match.group(0).lower()
            if not any(email.endswith(suffix) for suffix in ALLOWED_EMAIL_SUFFIXES):
                if b"." in email.split(b"@", 1)[1]:
                    errors.append(f"{rel_path}: contains non-noreply email address")
                    break

    if denylist:
        lower_data = data.lower()
        for term in denylist:
            if term in lower_data:
                errors.append(f"{rel_path}: matched an entry in local out-of-repo PII denylist")
                break

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Run repository privacy, security, and hygiene checks.")
    parser.add_argument(
        "--mode",
        choices=["tracked", "staged"],
        default="tracked",
        help="Check all tracked files (CI / pre-push) or currently staged files (pre-commit).",
    )
    args = parser.parse_args()

    files = git_files(args.mode)
    denylist = load_local_denylist()
    all_errors: list[str] = []

    for rel_path in files:
        all_errors.extend(check_file(rel_path, denylist))

    if all_errors:
        print("Hygiene check FAILED:", file=sys.stderr)
        for err in all_errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(f"Hygiene check passed ({len(files)} {args.mode} files checked).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
