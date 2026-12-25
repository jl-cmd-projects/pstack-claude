#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: local-sync.sh merge [<upstream-url>]
         three-way merge the newest upstream main into a clean checkout, then sync cursor/plugins
       local-sync.sh patch <fork/patches/name.patch>
         rewrite one fork patch from the working tree
       local-sync.sh check
         fail when the index differs from upstream plus the fork's own files, patches, and cursor pin
EOF
  exit 2
}

cd "$(git rev-parse --show-toplevel)"
marker=.github/upstream-commit
upstream_url=https://github.com/michael-denyer/pstack-claude.git
build_tree=.github/upstream-sync/build-tree.sh
sync_cursor=.github/upstream-sync/sync-cursor-upstream.sh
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
  else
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
  fi
  bash "$sync_cursor"
  git add -A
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

rebuild_with_cursor_pin() {
  local base_tree=$1 cursor_sha=$2 repo_root git_dir scratch
  set -euo pipefail
  repo_root=$(pwd)
  git_dir=$(git rev-parse --absolute-git-dir)
  scratch=$(mktemp -d)
  trap "rm -rf $(printf '%q' "$scratch")" EXIT
  mkdir -p "$scratch/work"
  GIT_DIR="$git_dir" GIT_INDEX_FILE="$scratch/index" git read-tree "$base_tree"
  (
    cd "$scratch/work"
    GIT_DIR="$git_dir" GIT_WORK_TREE=. GIT_INDEX_FILE="$scratch/index" git checkout-index -a -f
    if [ -d "$repo_root/node_modules" ] && [ ! -e node_modules ]; then
      ln -s "$repo_root/node_modules" node_modules
    fi
    if [ -d "$repo_root/plugins/node_modules" ] && [ ! -e plugins/node_modules ]; then
      ln -s "$repo_root/plugins/node_modules" plugins/node_modules
    fi
    bash "$sync_cursor" --pin "$cursor_sha" >&2
    if [ -L node_modules ]; then rm node_modules; fi
    if [ -L plugins/node_modules ]; then rm plugins/node_modules; fi
    GIT_DIR="$git_dir" GIT_WORK_TREE=. GIT_INDEX_FILE="$scratch/index" git add -A
    GIT_DIR="$git_dir" GIT_INDEX_FILE="$scratch/index" git write-tree
  )
}

check() {
  fetch_marker_commit
  index_tree=$(git write-tree)
  index_commit=$(git -c user.name=local-sync -c user.email=local-sync@invalid commit-tree "$index_tree" -m "index")
  rebuilt_tree=$(bash "$build_tree" "$upstream_commit" "$index_commit")
  rebuilt_cursor_sha=$(git cat-file blob "$rebuilt_tree:tools/upstream.json" 2> /dev/null | jq -r '.components.pstack.sha // empty')
  index_cursor_sha=$(git cat-file blob "$index_tree:tools/upstream.json" 2> /dev/null | jq -r '.components.pstack.sha // empty')
  if [ -n "$index_cursor_sha" ] && [ "$index_cursor_sha" != "$rebuilt_cursor_sha" ]; then
    rebuilt_tree=$(rebuild_with_cursor_pin "$rebuilt_tree" "$index_cursor_sha")
  fi
  if ! git diff --exit-code --stat "$rebuilt_tree" "$index_tree"; then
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
