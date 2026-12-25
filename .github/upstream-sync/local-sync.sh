#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: local-sync.sh merge [<upstream-url>]
         three-way merge the newest upstream main into a clean checkout and list the conflicts
       local-sync.sh patch <fork/patches/name.patch>
         rewrite one fork patch from the working tree
       local-sync.sh check
         fail when the index differs from upstream plus the fork's own files and patches
EOF
  exit 2
}

cd "$(git rev-parse --show-toplevel)"
marker=.github/upstream-commit
upstream_url=https://github.com/michael-denyer/pstack-claude.git
build_tree=.github/upstream-sync/build-tree.sh
FORK_OWNED_PATHS=$(sed -n 's/^  FORK_OWNED_PATHS: //p' .github/workflows/upstream-sync.yml)
export FORK_OWNED_PATHS

fetch_marker_commit() {
  upstream_commit=$(cat "$marker")
  git cat-file -e "$upstream_commit^{commit}" 2> /dev/null ||
    git fetch --quiet --depth=1 "$upstream_url" "$upstream_commit"
}

merge() {
  if [ -n "$(git status --porcelain)" ]; then
    echo "local-sync.sh merge needs a clean checkout" >&2
    exit 1
  fi
  fetch_marker_commit
  git fetch --quiet --depth=1 "$1" main
  new_commit=$(git rev-parse FETCH_HEAD)
  if [ "$new_commit" = "$upstream_commit" ]; then
    echo "already at ${upstream_commit:0:7}"
    return
  fi
  status=0
  merged=$(git merge-tree --write-tree --name-only --no-messages --merge-base="$upstream_commit" HEAD "$new_commit") || status=$?
  if [ "$status" -gt 1 ]; then
    exit "$status"
  fi
  git read-tree --reset -u "$(head -n 1 <<< "$merged")"
  echo "$new_commit" > "$marker"
  git add -- "$marker"
  echo "merged ${upstream_commit:0:7}..${new_commit:0:7}"
  if [ "$status" -eq 1 ]; then
    echo "settle these files, rewrite their patches, then run check:"
    tail -n +2 <<< "$merged" | sed '/^$/d; s/^/  /'
    exit 1
  fi
}

patch() {
  target=$1
  [ -f "$target" ] || usage
  fetch_marker_commit
  mapfile -t files < <(git apply --numstat "$target" | cut -f3)
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  export GIT_INDEX_FILE="$scratch/index"
  git read-tree "$upstream_commit"
  for other in fork/patches/*.patch; do
    [ "$other" != "$target" ] || continue
    for file in "${files[@]}"; do
      git apply --cached --include="$file" "$other"
    done
  done
  base=$(git write-tree)
  git add --intent-to-add -- "${files[@]}"
  git diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ "$base" -- "${files[@]}" > "$scratch/new.patch"
  if [ ! -s "$scratch/new.patch" ]; then
    echo "the working tree holds no change that $target would carry" >&2
    exit 1
  fi
  mv "$scratch/new.patch" "$target"
}

check() {
  fetch_marker_commit
  index_tree=$(git write-tree)
  index_commit=$(git -c user.name=local-sync -c user.email=local-sync@invalid commit-tree "$index_tree" -m "index")
  rebuilt_tree=$("$build_tree" "$upstream_commit" "$index_commit")
  compared=()
  if ! git diff --quiet "$rebuilt_tree" "$index_tree" -- tools/upstream.json; then
    echo "the last sync took cursor/plugins commits newer than upstream's pin, so only the merged hooks are compared"
    compared=(-- plugins/pstack/hooks/hooks.json)
  fi
  if ! git diff --exit-code --stat "$rebuilt_tree" "$index_tree" "${compared[@]}"; then
    echo "these files differ from upstream ${upstream_commit:0:7} plus fork/, so the next sync would undo them" >&2
    exit 1
  fi
  echo "fork/ rebuilds the committed tree on upstream ${upstream_commit:0:7}"
}

case "${1:-}" in
  merge) merge "${2:-$upstream_url}" ;;
  patch) patch "${2:-}" ;;
  check) check ;;
  *) usage ;;
esac
