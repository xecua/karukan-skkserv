#!/usr/bin/env bash
# Check whether upstream karukan has changes that matter to karukan-skkserv
# since the revision pinned in Cargo.lock.
#
# Usage: scripts/check-karukan-update.sh <upstream-clone-dir> <pr-body-file>
#
# Only changes under these paths count (dependency-only bumps are ignored):
#   karukan-engine/   the conversion engine
#   karukan-im/core/  karukan_im::config::Settings is used by this server
#   .cargo/config.toml  copied into this repository
#
# Prints `changed=true|false`, `old=<sha>` and `new=<sha>` (to $GITHUB_OUTPUT
# when set, otherwise to stdout). When changed=true, a PR description listing
# the relevant commits is written to <pr-body-file>.
#
# UPSTREAM_URL overrides the clone source (for testing).

set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <upstream-clone-dir> <pr-body-file>" >&2
  exit 2
fi

upstream_dir=$1
body_file=$2
upstream_url=${UPSTREAM_URL:-https://github.com/togatoga/karukan}
cd "$(dirname "$0")/.."

emit() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s\n' "$1" >>"$GITHUB_OUTPUT"
  else
    printf '%s\n' "$1"
  fi
}

# The revision currently locked for karukan-engine.
old=$(awk '
  $0 == "name = \"karukan-engine\"" { found = 1; next }
  found && /^source = / { sub(/.*#/, ""); sub(/"$/, ""); print; exit }
' Cargo.lock)
if ! [[ "$old" =~ ^[0-9a-f]{40}$ ]]; then
  echo "could not read the karukan-engine revision from Cargo.lock" >&2
  exit 1
fi

# A blobless clone keeps full history for `git log` but skips file contents.
if [ -d "$upstream_dir/.git" ]; then
  git -C "$upstream_dir" fetch --quiet origin main
else
  git clone --quiet --filter=blob:none --no-checkout --branch main \
    "$upstream_url" "$upstream_dir"
fi
new=$(git -C "$upstream_dir" rev-parse origin/main)

emit "old=$old"
emit "new=$new"

if [ "$old" = "$new" ]; then
  echo "already up to date ($new)" >&2
  emit "changed=false"
  exit 0
fi

paths=(
  karukan-engine
  karukan-im/core
  .cargo/config.toml
  ':(exclude)karukan-engine/Cargo.toml'
  ':(exclude)karukan-im/core/Cargo.toml'
)

if ! git -C "$upstream_dir" cat-file -e "$old^{commit}" 2>/dev/null; then
  # The pinned commit is gone from upstream (history rewrite): cannot diff.
  commits="- （pin していたコミット \`${old:0:7}\` が upstream の履歴にないため、一覧を作れません。compare のリンクで確認してください）"
else
  commits=$(git -C "$upstream_dir" log --no-merges --format='- %h %s' \
    "$old..$new" -- "${paths[@]}")
fi

if [ -z "$commits" ]; then
  echo "upstream moved ${old:0:7}..${new:0:7}, but nothing relevant changed" >&2
  emit "changed=false"
  exit 0
fi

total=$(git -C "$upstream_dir" rev-list --count "$old..$new" 2>/dev/null || echo '?')
{
  echo "karukan を \`${old:0:7}\` から \`${new:0:7}\` に更新します。"
  echo
  echo "[compare](https://github.com/togatoga/karukan/compare/${old}...${new})（upstream 全体で ${total} コミット）"
  echo
  echo "### skkserv に関係する変更"
  echo
  echo "\`karukan-engine/\`、\`karukan-im/core/\`、\`.cargo/config.toml\` に触れたコミットです（依存バージョンだけの更新は除外）。"
  echo
  echo "$commits"
} >"$body_file"

emit "changed=true"
