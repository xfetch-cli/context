#!/usr/bin/env bash
# Switch every xfetch clone under a directory to dev (tracking origin/dev).
# Repositories without a dev branch are left on their current branch.
#
# Usage: switch-dev.sh [search-dir]
#   search-dir defaults to the current directory.
set -euo pipefail

dir=${1:-$PWD}
shopt -s nullglob

if ! command -v git >/dev/null 2>&1; then
  echo "git not found" >&2
  exit 1
fi

for path in "$dir"/* "$dir"/.[!.]*; do
  [ -d "$path/.git" ] || continue
  name=${path##*/}

  git -C "$path" fetch --quiet origin --prune || true

  if ! git -C "$path" show-ref --verify --quiet refs/remotes/origin/dev; then
    echo "keep  $name on $(git -C "$path" rev-parse --abbrev-ref HEAD) (no dev)"
    continue
  fi

  if ! git -C "$path" checkout --quiet dev 2>/dev/null; then
    git -C "$path" checkout --quiet -b dev --track origin/dev
  fi
  echo "dev   $name"
done
