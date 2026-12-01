#!/usr/bin/env python3
"""Refuse content that must not enter this public repository.

Checks files for credentials, personal and machine details, binaries,
archives and oversized files. Gzip files are scanned decompressed. Run it on
the repository, or on a candidate directory before adding it:

    tools/content_gate.py --all
    tools/content_gate.py --root /path/to/candidate

Rules specific to one person or machine are not listed here, since listing
them would publish them. They are read from ``$MTGAI_PRIVATE_RULES`` or
``~/.config/mtgai/content-gate-private.txt`` when that file exists:

    some exact text               case-insensitive substring of content or path
    regex NAME PATTERN            regular expression matched against content
    path PATTERN                  regular expression matched against the path

CI has no such file and applies the generic rules only.
"""

import argparse
import fnmatch
import gzip
import os
from pathlib import Path
import re
import subprocess
import sys

MAX_BYTES = 2 * 1024 * 1024
MAX_UNPACKED = 16 * 1024 * 1024
ALLOW_FILE = "content-gate-allow.txt"

FORBIDDEN_SUFFIXES = {
    # Compiled or binary outputs.
    ".pyc", ".so", ".dll", ".exe", ".o", ".a", ".cubin", ".ptx",
    # Model weights and opaque Python objects.
    ".pt", ".pth", ".ckpt", ".pickle", ".pkl", ".npy", ".npz",
    # Archives hide their contents from review.
    ".tar", ".tgz", ".zip", ".7z", ".xz", ".bz2",
    # Card art, screenshots and audio.
    ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".ogg", ".wav", ".mp3",
    ".mp4", ".bundle", ".unity3d",
}  # fmt: skip

FORBIDDEN_PATHS = (
    r"(^|/)\.local(/|$)",
    r"(^|/)__pycache__/",
    r"\.tar\.gz$",
)

RULES = {
    "private-key": r"-----BEGIN [A-Z ]*PRIVATE KEY-----",
    "aws-key": r"\bAKIA[0-9A-Z]{16}\b",
    "github-token": r"\bgh[pousr]_[A-Za-z0-9]{36,}",
    "api-key": r"\bsk-(?:proj-)?[A-Za-z0-9_-]{32,}",
    "slack-token": r"\bxox[baprs]-[A-Za-z0-9-]{10,}",
    "wireguard-key": r"(?i:private_?key[\"']?\s*[=:]\s*[\"']?[A-Za-z0-9+/]{42,43}=)",
    "password": r"(?i:\b(password|passwd|pwd)[\"']?\s*[:=]\s*[\"'][^\"'\s]{6,}[\"'])",
    "bearer-token": r"(?i:bearer\s+[A-Za-z0-9._-]{20,})",
    "jwt": r"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}",
    "home-path": r"/home/[a-z_][a-z0-9_-]*/|/Users/[^/\s\"']+/|[A-Z]:\\+Users\\+",
    # Private LAN and carrier-grade NAT ranges; loopback and 10.x are left alone.
    "private-ip": r"\b(?:100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])|192\.168)\.\d{1,3}\.\d{1,3}\b",
    # Limited to common mail domains so that matrix products (a @ b.T) do not match.
    "email": r"\b[A-Za-z0-9._%+-]+@(?!users\.noreply\.github\.com|example\.)"
    r"(?:[A-Za-z0-9-]+\.)+(?:com|net|org|io|me|dev|edu|gov|co|us|uk|de|fr|jp|ca|au|app|ai)\b",
    "uuid": r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b",
    "flavor-or-art": r"(?i:[\"'](?:flavor_?text|artist(?:_?credit)?)[\"']\s*:)",
}
COMPILED = {name: re.compile(pattern) for name, pattern in RULES.items()}


def private_rules():
    """Return (substrings, content regexes by name, path regexes) kept off the repo."""
    path = os.environ.get("MTGAI_PRIVATE_RULES")
    path = (
        Path(path) if path else Path.home() / ".config/mtgai/content-gate-private.txt"
    )
    strings, patterns, paths = [], {}, []
    if not path.is_file():
        return strings, patterns, paths
    for number, line in enumerate(path.read_text().splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        kind, _, rest = line.partition(" ")
        if kind == "regex":
            name, _, pattern = rest.strip().partition(" ")
            if not pattern.strip():
                raise SystemExit(f"{path}:{number}: expected 'regex NAME PATTERN'")
            patterns[name] = re.compile(pattern.strip())
        elif kind == "path":
            paths.append(re.compile(rest.strip()))
        else:
            strings.append(line.lower())
    return strings, patterns, paths


def load_allowances(root):
    """Lines of ``rule path-glob # reason``; an allowance without a reason is an error."""
    path = root / ALLOW_FILE
    allowances = []
    if not path.is_file():
        return allowances
    for number, line in enumerate(path.read_text().splitlines(), 1):
        entry, _, reason = line.partition("#")
        if not entry.strip():
            continue
        parts = entry.split()
        if len(parts) != 2 or not reason.strip():
            raise SystemExit(
                f"{ALLOW_FILE}:{number}: expected 'rule path-glob # reason'"
            )
        if parts[0] not in ("*", *RULES, *PATH_RULES):
            raise SystemExit(f"{ALLOW_FILE}:{number}: unknown rule {parts[0]}")
        allowances.append(tuple(parts))
    return allowances


PATH_RULES = (
    "forbidden-type",
    "forbidden-path",
    "too-large",
    "private-string",
    "private-pattern",
    "private-path",
)


def allowed(allowances, rule, relative):
    return any(
        name in ("*", rule) and fnmatch.fnmatch(relative, glob)
        for name, glob in allowances
    )


def excerpt(text):
    text = " ".join(text.split())
    return text if len(text) <= 60 else text[:57] + "..."


def check_text(text, private):
    """Content findings as (line, rule, detail); shared by files and messages."""
    findings = []
    strings, patterns, _ = private
    lower_text = text.lower()
    for secret in strings:
        index = lower_text.find(secret)
        if index >= 0:
            line = text.count("\n", 0, index) + 1
            findings.append((line, "private-string", f"contains {secret[:2]}***"))
    for rule, pattern in COMPILED.items():
        match = pattern.search(text)
        if match:
            line = text.count("\n", 0, match.start()) + 1
            findings.append((line, rule, excerpt(match.group(0))))
    for name, pattern in patterns.items():
        match = pattern.search(text)
        if match:
            line = text.count("\n", 0, match.start()) + 1
            findings.append((line, "private-pattern", f"matches private rule {name}"))
    return findings


def commit_message_text(path):
    """The message as git will record it: comment lines and the diff are dropped."""
    lines = []
    for line in Path(path).read_text(errors="replace").splitlines():
        if line.startswith("# ------------------------ >8 ------------------------"):
            break
        if not line.startswith("#"):
            lines.append(line)
    return "\n".join(lines)


def check_file(root, relative, private, allowances):
    findings = []

    def report(rule, detail, line=None):
        if not allowed(allowances, rule, relative):
            findings.append((relative, line, rule, detail))

    path = root / relative
    lowered = relative.lower()
    strings, _, private_paths = private
    for secret in strings:
        if secret in lowered:
            report("private-string", f"path contains {secret[:2]}***")
    for pattern in FORBIDDEN_PATHS:
        if re.search(pattern, relative):
            report("forbidden-path", "local data, cache or archive path")
            break
    if any(pattern.search(relative) for pattern in private_paths):
        report("private-path", "path matches a private rule")
    suffix = Path(lowered).suffix
    if suffix in FORBIDDEN_SUFFIXES:
        report("forbidden-type", f"{suffix} files are not kept in this repository")
    if path.is_symlink():
        report("forbidden-type", "symlinks are not kept in this repository")
        return findings
    # A file already rejected for size is not scanned further.
    size = path.stat().st_size
    if size > MAX_BYTES:
        megabytes = f"{size / 1048576:.1f} MB exceeds {MAX_BYTES // 1048576} MB"
        report("too-large", megabytes)
        return findings
    data = path.read_bytes()
    if suffix == ".gz":
        try:
            with gzip.open(path) as stream:
                data = stream.read(MAX_UNPACKED + 1)
        except (OSError, EOFError):
            report("forbidden-type", "unreadable gzip file")
            return findings
        if len(data) > MAX_UNPACKED:
            limit = MAX_UNPACKED // 1048576
            report("too-large", f"unpacks to more than {limit} MB")
            return findings
    text = data.decode("utf-8", errors="replace")
    for line, rule, detail in check_text(text, private):
        report(rule, detail, line)
    return findings


def tracked_files(root):
    output = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=root,
        check=True,
        capture_output=True,
    ).stdout
    return [name for name in output.decode().split("\0") if name]


def tree_files(root):
    return sorted(
        str(path.relative_to(root))
        for path in root.rglob("*")
        if (path.is_file() or path.is_symlink())
        and ".git" not in path.relative_to(root).parts
    )


def check_identity(private):
    findings = []
    for variable in ("GIT_AUTHOR_IDENT", "GIT_COMMITTER_IDENT"):
        ident = subprocess.run(
            ["git", "var", variable], check=True, capture_output=True, text=True
        ).stdout.lower()
        for secret in private[0]:
            if secret in ident:
                findings.append(("<commit identity>", None, "private-string", variable))
    return findings


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("files", nargs="*")
    parser.add_argument(
        "--all", action="store_true", help="check every file in the repository"
    )
    parser.add_argument(
        "--root", type=Path, help="check a directory tree as a candidate root"
    )
    parser.add_argument(
        "--identity", action="store_true", help="check the commit identity"
    )
    parser.add_argument(
        "--message", type=Path, help="check a commit message file (commit-msg hook)"
    )
    args = parser.parse_args(argv)
    private = private_rules()
    if args.root:
        root = args.root.resolve()
        names = tree_files(root)
        allowances = []
    else:
        root = Path(__file__).resolve().parents[1]
        names = tracked_files(root) if args.all else args.files
        allowances = load_allowances(root)
    findings = []
    for name in names:
        if (root / name).is_file() or (root / name).is_symlink():
            findings += check_file(root, name, private, allowances)
    if args.identity:
        findings += check_identity(private)
    if args.message:
        message = commit_message_text(args.message)
        findings += [
            ("<commit message>", line, rule, detail)
            for line, rule, detail in check_text(message, private)
        ]
    for relative, line, rule, detail in findings:
        location = relative if line is None else f"{relative}:{line}"
        print(f"{location}: {rule}: {detail}")
    if findings:
        print(
            f"content gate: {len(findings)} finding(s) in {len(names)} file(s)",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
