#!/usr/bin/env bash
set -euo pipefail

# Sync all studied reference repos (read-only fast-forward pull) and discover
# related macOS (Swift) / Windows (Rust) file manager repos via GitHub CLI.

BASE_DIR="/Users/phile/Antigravity"
REPOS=(
  "Arke"
  "yazi"
  "WinRust"
  "glint"
  "strata-files"
  "rustyfiles"
)

echo "=== [1/2] Updating Reference Repos (git pull --ff-only) ==="
for name in "${REPOS[@]}"; do
  repo_dir="$BASE_DIR/$name"
  if [[ ! -d "$repo_dir/.git" ]]; then
    echo "SKIP: $name (not a git repo at $repo_dir)"
    continue
  fi
  echo "--- $name ---"
  before_rev=$(git -C "$repo_dir" rev-parse --short HEAD 2>/dev/null || echo "unknown")
  if git -C "$repo_dir" pull --ff-only --quiet; then
    after_rev=$(git -C "$repo_dir" rev-parse --short HEAD 2>/dev/null || echo "unknown")
    if [[ "$before_rev" != "$after_rev" ]]; then
      echo "UPDATED: $before_rev -> $after_rev"
      git -C "$repo_dir" log --oneline -n 5 "${before_rev}..${after_rev}"
    else
      echo "UP-TO-DATE ($after_rev)"
    fi
  else
    echo "WARN: $name pull --ff-only failed (kept at $before_rev)"
  fi
done

echo ""
echo "=== [2/2] Discovering Related File Manager / Indexing Repos ==="
if command -v gh >/dev/null 2>&1; then
  echo "--- Rust File Managers / Fast Indexing ---"
  gh search repos "file manager" --language rust --sort stars --limit 8 --json fullName,stargazersCount,updatedAt,description,url || true
  echo "--- Swift macOS File Managers ---"
  gh search repos "file manager macos" --language swift --sort stars --limit 8 --json fullName,stargazersCount,updatedAt,description,url || true
else
  echo "SKIP: gh CLI not installed; skipping GitHub discovery."
fi
