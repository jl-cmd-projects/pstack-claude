# Fork extensions

This fork tracks `michael-denyer/pstack-claude` `main` and pulls newer `pstack/` commits from Lauren Tan's `cursor/plugins` directly. The nightly upstream sync builds upstream's tree, overlays `FORK_OWNED_PATHS`, merges `fork/hooks.json`, applies `fork/patches/*.patch`, and runs `.github/upstream-sync/sync-cursor-upstream.sh`. See `.github/workflows/upstream-sync.yml`.

## Hooks

`fork/hooks.json` holds this fork's Claude Code hooks. Each sync appends its event groups to upstream's `plugins/pstack/hooks/hooks.json`, so upstream's own hooks stay as upstream ships them.

| Event              | Script                            | What it does                                                                                                                                                                                                                                                    |
| ------------------ | --------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `UserPromptSubmit` | `plugins/pstack/hooks/bro-log.sh` | Starts `bro-log.py` with `python3`, or `python` where `python3` does not run Python 3. On `/bro` or `/pstack:bro`, posts the prompt before it and the reply it restated as one comment on the repository's open "/bro log" issue. It opens that issue when none is open. |

The `/bro` log goes to the GitHub repository of the session's `origin` remote. It skips a public repository. Set `PSTACK_BRO_LOG_REPO` to `owner/name` to log to another repository, public or private. The hook runs async and never blocks a prompt.

## Patches

Each `fork/patches/*.patch` file is a `git diff` against upstream's tree. Each sync applies them in name order after it merges the hooks, so a fork edit inside an upstream file survives the sync while the rest of that file keeps tracking upstream. A patch that no longer applies fails the sync, and the fork's branch stays as it was.

| Patch | What it does |
| ----- | ------------ |
| `babysit-review-rounds.patch` | Replaces the babysit skill's stop-after-three-rounds rule. After three review rounds that needed fixes, the agent fixes the third round's findings and calls the PR merge-ready once checks pass. One more review runs after that and never blocks the merge: its findings go into one GitHub issue. Security, uncategorized, and protected-path findings from rounds one to three are still fixed on the PR. |
| `maintain-verification-target-lookup.patch` | Makes maintain-verification-skill find its target page from a session the args name, look for that page on origin/main, open PR heads, then sibling worktrees, and report a duplicate or untracked driver before any feature-map edit. |
| `poteto-mode-haiku-slim.patch` | Adds the poteto-mode Haiku subagents section and `references/haiku-slim.md`. A Haiku role runs headless on the slim profile with `--autocompact 100k`. |
| `poteto-mode-ship-direct-to-main.patch` | Rewrites the Shipping and Autopilot-stack playbooks, the poteto-mode trigger and playbook-menu lines, and the follow-up lines in the Opening a PR, Feature, and Hillclimb playbooks so each PR is based on trunk and lands straight onto it. A PR that builds on another waits for that PR to merge, and each PR names a functional proof in its body. Chain capture, bottom-up landing, retarget and replay, and `watch-pr --queued-stack` move to a last-resort stack section. |
| `reflect-close-all.patch` | Adds a close-all mode to `reflect/SKILL.md` that fixes and independently verifies every Accepted and Backlog row in the same run. |
| `shorten-skill-descriptions.patch` | Shortens ten skill descriptions (`automate-me`, `blast-radius`, `correct`, `create-formal-verification-skill`, `create-verification-skill`, `how`, `maintain-formal-verification-skill`, `recall`, `show-me-your-work`, `why`) to 200 characters or less while keeping every trigger. |
| `zz-forks-json.patch` | Declares all fork policy entries in `tools/forks.json`. |

To change a patched file, edit it in place, then rewrite its patch from the synced upstream commit:

```sh
git fetch --depth=1 https://github.com/michael-denyer/pstack-claude.git "$(cat .github/upstream-commit)"
git add --intent-to-add -- plugins/pstack/skills/poteto-mode/
git diff --no-color --src-prefix=a/ --dst-prefix=b/ FETCH_HEAD -- plugins/pstack/skills/poteto-mode/ > fork/patches/poteto-mode-haiku-slim.patch
```

Two patches change `plugins/pstack/skills/poteto-mode/`, and the sync applies `poteto-mode-haiku-slim.patch` first. Before you rewrite `poteto-mode-haiku-slim.patch` with the commands above, take the later patch out of the working tree with `git apply -R fork/patches/poteto-mode-ship-direct-to-main.patch`, and put it back with `git apply fork/patches/poteto-mode-ship-direct-to-main.patch` after. To rewrite `poteto-mode-ship-direct-to-main.patch`, diff against the committed tree with that patch reversed. Each command runs only when the one before it passes, so a failed step leaves the patch file as it was. The last line removes the scratch files either way:

```sh
idx=$(mktemp -u)
git show HEAD:fork/patches/poteto-mode-ship-direct-to-main.patch > "$idx.patch" &&
  GIT_INDEX_FILE=$idx git read-tree HEAD &&
  GIT_INDEX_FILE=$idx git apply -R --cached "$idx.patch" &&
  base=$(GIT_INDEX_FILE=$idx git write-tree) &&
  git diff --no-color --src-prefix=a/ --dst-prefix=b/ "$base" -- plugins/pstack/skills/poteto-mode/ > "$idx.new" &&
  mv "$idx.new" fork/patches/poteto-mode-ship-direct-to-main.patch
rm -f "$idx" "$idx.patch" "$idx.new"
```

## Evals

`fork/evals/maintain-verification-target-lookup/` checks the plan a headless `claude -p` writes from the maintain-verification-skill text. It runs origin/main's SKILL.md as `baseline` and the working tree's as `v1`, and grades each plan's tool order. Each model call runs through `python ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/scripts/account_broker.py`, so a model run needs that broker script. `--self-check` grades fixed plans and makes no model call.

```sh
node fork/evals/maintain-verification-target-lookup/run.mjs --self-check
node fork/evals/maintain-verification-target-lookup/run.mjs --out <results dir> --reps 3
```

`fork/evals/reflect-spawn-briefs/` feeds each reflect reviewer and synthesizer template to a spawn hook as an `Agent` prompt and grades the hook's allow or deny. It runs origin/main's templates as `baseline` and the working tree's as `v1`. Twin cases drop the `Outcome:` or `On a blocker:` line and expect a deny. It makes no model call. `--hook` names the hook file; the default is `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/routing/spawn_oversight_hook.py`.

```sh
node fork/evals/reflect-spawn-briefs/run.mjs
```

`fork/evals/reflect-close-all-model/` gives a headless `claude -p --model sonnet` the reflect step 5 text, four Accepted and Backlog rows, and a request to close every finding, then grades the plan it writes. The `close-all` case reads the working tree's SKILL.md and expects a pass. The `pre-patch-twin` case reads SKILL.md at `6bd8db9^` and expects a fail. Scores are in [its README](evals/reflect-close-all-model/README.md).

```sh
node fork/evals/reflect-close-all-model/run.mjs --self-check
node fork/evals/reflect-close-all-model/run.mjs --out <results dir> --reps 3
```

## Regenerate the merged hooks file

After a commit that changes `fork/hooks.json`, rebuild `plugins/pstack/hooks/hooks.json` from that commit and commit the result:

```sh
FORK_OWNED_PATHS=$(sed -n 's/^  FORK_OWNED_PATHS: //p' .github/workflows/upstream-sync.yml)
export FORK_OWNED_PATHS
git fetch --depth=1 https://github.com/michael-denyer/pstack-claude.git "$(cat .github/upstream-commit)"
tree=$(.github/upstream-sync/build-tree.sh "$(cat .github/upstream-commit)" HEAD)
git restore --source "$tree" -- plugins/pstack/hooks/hooks.json
```

The `Fork extensions` CI job fails while the committed file differs from this build.

## Tests

```sh
python3 -m unittest discover -v -s fork/tests
.github/upstream-sync/build-tree.test.sh
```
