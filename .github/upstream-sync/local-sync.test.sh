#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT

upstream_repo="$sandbox/upstream"
fork_repo="$sandbox/fork"
cursor_head_file="$sandbox/cursor-head"

write() {
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" > "$1"
}

git init -q -b main "$upstream_repo"
git -C "$upstream_repo" config user.name test
git -C "$upstream_repo" config user.email test@example.com
write "$upstream_repo/README.md" "upstream readme"
write "$upstream_repo/tools/upstream.json" '{"components":{"pstack":{"sha":"1111111"}}}'
write "$upstream_repo/plugins/pstack/hooks/hooks.json" '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"start"}]}]}}'
write "$upstream_repo/plugins/pstack/skill.md" "cursor-1111111"
git -C "$upstream_repo" add -A
git -C "$upstream_repo" commit -qm "upstream initial"
upstream_sha=$(git -C "$upstream_repo" rev-parse HEAD)

git clone -q "$upstream_repo" "$fork_repo"
git -C "$fork_repo" config user.name test
git -C "$fork_repo" config user.email test@example.com
write "$fork_repo/.github/upstream-commit" "$upstream_sha"
write "$fork_repo/.github/workflows/upstream-sync.yml" "env:
  FORK_OWNED_PATHS: .github fork"
mkdir -p "$fork_repo/.github/upstream-sync"
cp "$script_dir/build-tree.sh" "$fork_repo/.github/upstream-sync/build-tree.sh"
cp "$script_dir/local-sync.sh" "$fork_repo/.github/upstream-sync/local-sync.sh"
cat > "$fork_repo/.github/upstream-sync/sync-cursor-upstream.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
pin=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --pin)
      pin="${2:?}"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
pinned=$(jq -r '.components.pstack.sha' tools/upstream.json)
target="${pin:-$(cat "${TEST_CURSOR_HEAD_FILE:?}")}"
if [ "$target" = "$pinned" ]; then
  echo "cursor/plugins pstack already at ${pinned}"
  exit 0
fi
printf '{"components":{"pstack":{"sha":"%s"}}}\n' "$target" > tools/upstream.json
printf 'cursor-%s\n' "$target" > plugins/pstack/skill.md
echo "synced cursor/plugins pstack: ${pinned} -> ${target}"
if [ -n "${TEST_SYNC_CURSOR_EXIT_CODE:-}" ]; then
  exit "$TEST_SYNC_CURSOR_EXIT_CODE"
fi
EOF
chmod +x "$fork_repo/.github/upstream-sync/build-tree.sh" \
  "$fork_repo/.github/upstream-sync/local-sync.sh" \
  "$fork_repo/.github/upstream-sync/sync-cursor-upstream.sh"
git -C "$fork_repo" add -A
git -C "$fork_repo" commit -qm "fork baseline"
baseline_sha=$(git -C "$fork_repo" rev-parse HEAD)

failures=0

cd "$fork_repo"

printf '{"components":{"pstack":{"sha":"2222222"}}}\n' > tools/upstream.json
printf 'cursor-2222222\n' > plugins/pstack/skill.md
git add tools/upstream.json plugins/pstack/skill.md
check_tmp="$sandbox/check-tmp"
mkdir -p "$check_tmp"
check_err=""
if ! check_err=$(TMPDIR="$check_tmp" bash .github/upstream-sync/local-sync.sh check 2>&1 >/dev/null); then
  echo "FAIL clean cursor pin advance failed check: $check_err"
  failures=$((failures + 1))
elif grep -q "unbound variable" <<< "$check_err"; then
  echo "FAIL check printed unbound variable on stderr: $check_err"
  failures=$((failures + 1))
elif [ -n "$(ls -A "$check_tmp")" ]; then
  echo "FAIL check leaked temporary directory in TMPDIR: $(ls -A "$check_tmp")"
  failures=$((failures + 1))
fi

if TMPDIR="$check_tmp" TEST_SYNC_CURSOR_EXIT_CODE=1 bash .github/upstream-sync/local-sync.sh check > /dev/null 2>&1; then
  echo "FAIL check succeeded when sync-cursor-upstream.sh exited non-zero"
  failures=$((failures + 1))
elif [ -n "$(ls -A "$check_tmp")" ]; then
  echo "FAIL failed check leaked temporary directory in TMPDIR: $(ls -A "$check_tmp")"
  failures=$((failures + 1))
fi

printf 'unrelated staged edit\n' > README.md
git add README.md
check_output=""
if check_output=$(bash .github/upstream-sync/local-sync.sh check 2>&1); then
  echo "FAIL check accepted unrelated staged edit when cursor pin differed"
  failures=$((failures + 1))
elif ! grep -q "README.md" <<< "$check_output"; then
  echo "FAIL check rejected edit without naming README.md: $check_output"
  failures=$((failures + 1))
fi

git reset --hard -q "$baseline_sha"
printf '2222222\n' > "$cursor_head_file"
if ! TEST_CURSOR_HEAD_FILE="$cursor_head_file" bash .github/upstream-sync/local-sync.sh merge "$upstream_repo" > /dev/null 2>&1; then
  echo "FAIL merge failed on cursor-only update"
  failures=$((failures + 1))
fi
merged_pin=$(jq -r '.components.pstack.sha' tools/upstream.json)
merged_skill=$(cat plugins/pstack/skill.md)
if [ "$merged_pin" != "2222222" ] || [ "$merged_skill" != "cursor-2222222" ]; then
  echo "FAIL merge skipped cursor-only update: pin=$merged_pin skill=$merged_skill"
  failures=$((failures + 1))
fi
if ! check_err=$(TMPDIR="$check_tmp" bash .github/upstream-sync/local-sync.sh check 2>&1 >/dev/null); then
  echo "FAIL check failed after cursor-only merge: $check_err"
  failures=$((failures + 1))
elif grep -q "unbound variable" <<< "$check_err"; then
  echo "FAIL check after cursor-only merge printed unbound variable: $check_err"
  failures=$((failures + 1))
elif [ -n "$(ls -A "$check_tmp")" ]; then
  echo "FAIL check after cursor-only merge leaked TMPDIR: $(ls -A "$check_tmp")"
  failures=$((failures + 1))
fi

git commit -qm "apply cursor-only update"
if ! TEST_CURSOR_HEAD_FILE="$cursor_head_file" bash .github/upstream-sync/local-sync.sh merge "$upstream_repo" > /dev/null 2>&1; then
  echo "FAIL merge failed when both upstream and cursor were current"
  failures=$((failures + 1))
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "FAIL no-op merge left working tree dirty"
  failures=$((failures + 1))
fi

if [ "$failures" -ne 0 ]; then
  exit 1
fi
echo "local-sync.sh: all checks passed"
