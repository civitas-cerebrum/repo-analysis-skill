#!/usr/bin/env python3
"""
plan-fleet.py — build a fleet plan for the deep-dive workflow.

Enumerates files in scope (via `git ls-files`, so .gitignore is respected),
filters out un-read-worthy paths (binaries, lockfiles, oversize data, vendored
dirs), bin-packs the survivors into N agents by size (largest-first greedy),
and writes a JSON plan that the orchestrator + hooks both consume.

Usage:
  plan-fleet.py --repo-root REPO [--scope PATH ...] --out PLAN.json
                [--max-agents N] [--target-bytes-per-agent N]
                [--max-file-bytes N]

Output schema:
  {
    "repo_root": "...",
    "scope": ["src/", ...],          # input scope, [] = whole repo
    "totalBytes": int,
    "totalFiles": int,
    "agents": [
      { "id": "agent-1", "files": ["src/foo.ts", ...], "bytes": int }
    ],
    "filteredOut": [
      { "path": "package-lock.json", "reason": "lockfile" }
    ]
  }
"""

import argparse, json, os, subprocess, sys
from pathlib import Path

# --- read-worthiness filters ---

# Extensions that are almost never useful to read for design comprehension.
BINARY_EXTS = {
    # images
    ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".tiff", ".ico", ".webp", ".svg",
    # video / audio
    ".mp3", ".mp4", ".mov", ".webm", ".wav", ".ogg",
    # archives
    ".zip", ".tar", ".gz", ".tgz", ".bz2", ".xz", ".7z", ".rar",
    # binaries
    ".exe", ".dll", ".so", ".dylib", ".class", ".jar", ".war", ".pyc", ".o",
    # fonts
    ".woff", ".woff2", ".ttf", ".otf", ".eot",
    # docs
    ".pdf", ".doc", ".docx", ".xls", ".xlsx",
}

# Filename patterns that are noise even if they're text.
LOCKFILE_NAMES = {
    "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb",
    "Cargo.lock", "composer.lock", "Gemfile.lock", "Pipfile.lock", "poetry.lock",
    "go.sum",
}

# Path components that strongly suggest "do not read" (third-party, generated, cache).
EXCLUDED_DIR_COMPONENTS = {
    "node_modules", "vendor", ".venv", "venv", "env",
    "dist", "build", "out", "target",
    ".git", ".svn", ".hg",
    ".cache", ".next", ".nuxt", ".turbo",
    "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache",
    "coverage", ".coverage", ".nyc_output",
    "playwright-report", "test-results",
}

# Files that are typically generated and have low signal-per-byte.
GENERATED_PATTERNS = (
    ".min.js", ".min.css", ".bundle.js", ".d.ts.map", ".js.map", ".css.map",
)


def filter_reason(path: str, size: int, max_file_bytes: int) -> str | None:
    """Return None if file is read-worthy, else a short reason string."""
    p = Path(path)

    # Excluded dir components anywhere in the path.
    for part in p.parts:
        if part in EXCLUDED_DIR_COMPONENTS:
            return f"in excluded dir ({part})"

    # Lockfiles by name.
    if p.name in LOCKFILE_NAMES:
        return "lockfile"

    # Binary by extension.
    if p.suffix.lower() in BINARY_EXTS:
        return "binary/asset"

    # Generated bundles by suffix pattern.
    for pat in GENERATED_PATTERNS:
        if path.endswith(pat):
            return "generated bundle"

    # Oversize.
    if size > max_file_bytes:
        return f"oversize ({size} bytes > {max_file_bytes} cap)"

    return None


# --- file enumeration ---

def list_files(repo_root: str, scope: list[str]) -> list[str]:
    """Return tracked files (paths relative to repo_root). Scope filters by prefix."""
    cmd = ["git", "-C", repo_root, "ls-files", "-z"]
    if scope:
        cmd.extend(scope)
    try:
        out = subprocess.check_output(cmd, stderr=subprocess.STDOUT)
    except subprocess.CalledProcessError as e:
        sys.exit(f"plan-fleet: `git ls-files` failed in {repo_root}: {e.output.decode(errors='replace')}")
    return [p for p in out.decode().split("\x00") if p]


# --- bin packing ---

def plan_agents(files_with_sizes: list[tuple[str, int]],
                target_bytes_per_agent: int,
                max_agents: int) -> list[dict]:
    """Largest-first greedy bin-pack. Returns list of {id, files[], bytes}."""
    total_bytes = sum(s for _, s in files_with_sizes)
    if total_bytes == 0:
        return []
    n_agents = max(1, min(max_agents, -(-total_bytes // target_bytes_per_agent)))

    # Sort largest first so big files anchor bins early.
    sorted_files = sorted(files_with_sizes, key=lambda t: -t[1])
    bins = [{"id": f"agent-{i+1}", "files": [], "bytes": 0} for i in range(n_agents)]

    for path, size in sorted_files:
        # Place into the currently-smallest bin.
        target = min(bins, key=lambda b: b["bytes"])
        target["files"].append(path)
        target["bytes"] += size

    # Drop any empty bins (possible if n_agents > files).
    bins = [b for b in bins if b["files"]]
    return bins


# --- main ---

def main(argv):
    ap = argparse.ArgumentParser(description="Build a deep-dive fleet plan.")
    ap.add_argument("--repo-root", required=True)
    ap.add_argument("--scope", action="append", default=[],
                    help="Path within repo to limit scope to. Repeat for multiple. Empty = whole repo.")
    ap.add_argument("--out", required=True)
    ap.add_argument("--max-agents", type=int, default=8)
    ap.add_argument("--target-bytes-per-agent", type=int, default=100_000)
    ap.add_argument("--max-file-bytes", type=int, default=100_000)
    args = ap.parse_args(argv)

    repo_root = os.path.abspath(args.repo_root)

    candidates = list_files(repo_root, args.scope)
    keep, drop = [], []
    for rel in candidates:
        full = os.path.join(repo_root, rel)
        try:
            size = os.path.getsize(full)
        except OSError:
            drop.append({"path": rel, "reason": "stat failed (gone or symlink)"})
            continue
        reason = filter_reason(rel, size, args.max_file_bytes)
        if reason:
            drop.append({"path": rel, "reason": reason})
        else:
            keep.append((rel, size))

    agents = plan_agents(keep, args.target_bytes_per_agent, args.max_agents)

    plan = {
        "repo_root": repo_root,
        "scope": args.scope,
        "totalBytes": sum(s for _, s in keep),
        "totalFiles": len(keep),
        "agents": agents,
        "filteredOut": drop,
    }

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w") as f:
        json.dump(plan, f, indent=2)
        f.write("\n")

    # Print a compact summary to stdout.
    print(f"plan-fleet: {plan['totalFiles']} files, {plan['totalBytes']} bytes, {len(agents)} agents -> {args.out}")
    for a in agents:
        print(f"  {a['id']}: {len(a['files'])} files, {a['bytes']} bytes")
    if drop:
        print(f"  (filtered out {len(drop)} files)")


if __name__ == "__main__":
    main(sys.argv[1:])
