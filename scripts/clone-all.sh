#!/usr/bin/env bash
# Clone every xfetch repository (xfetch-cli + xfetch-layers) in canonical order
# and check out dev (tracking origin/dev) wherever that branch exists.
#
# Usage: clone-all.sh [target-dir]
#   target-dir defaults to the current directory.
#
# Full clones are used, so every remote branch is fetched. Existing clones are
# kept and only updated to dev; nothing is deleted.
set -euo pipefail

REPOS=(
  xfetch-cli/xfetch
  xfetch-cli/api
  xfetch-cli/plugins
  xfetch-cli/effects
  xfetch-cli/extensions
  xfetch-cli/commands
  xfetch-cli/configs
  xfetch-cli/themes
  xfetch-cli/logos
  xfetch-cli/assets
  xfetch-cli/web
  xfetch-cli/homebrew-tap
  xfetch-cli/context
  xfetch-cli/.github
  xfetch-layers/catalog
  xfetch-layers/dev
  xfetch-layers/git
  xfetch-layers/security
  xfetch-layers/docs
)

target=${1:-$PWD}
mkdir -p "$target"

if ! command -v git >/dev/null 2>&1; then
  echo "git not found" >&2
  exit 1
fi

failed=0
for repo in "${REPOS[@]}"; do
  name=${repo##*/}
  dest="$target/$name"

  if [ -d "$dest/.git" ]; then
    echo "skip  $repo (exists at $dest)"
  elif git clone --quiet "https://github.com/$repo.git" "$dest"; then
    echo "clone $repo -> $dest"
  else
    echo "FAIL  $repo" >&2
    failed=$((failed + 1))
    continue
  fi

  git -C "$dest" fetch --quiet --all --prune || true

  if git -C "$dest" show-ref --verify --quiet refs/remotes/origin/dev; then
    if ! git -C "$dest" checkout --quiet dev 2>/dev/null; then
      git -C "$dest" checkout --quiet -b dev --track origin/dev
    fi
    echo "  dev  $name"
  else
    echo "  keep $name on $(git -C "$dest" rev-parse --abbrev-ref HEAD)"
  fi
done

if [ "$failed" -ne 0 ]; then
  echo "$failed clone(s) failed" >&2
  exit 1
fi
