### Autopilot-stack

Run the Autopilot-full playbook, but do not merge.

1. **In place of step 5, stop at verified.** Stop when each PR is verified and green at its current head, then hand the PRs to the operator. After the handoff, nobody pushes without the operator's go. Every loop tick prompt names this file, so each tick sees the no-merge rule.
2. **A PR that builds on another PR waits for that PR to merge.** Autopilot-full step 3 holds for every PR, so each one is based on trunk. Finish and verify the PR it builds on first. After that PR merges, branch the next PR from the updated trunk per `playbooks/opening-a-pr.md`. A shared helper lands first as its own PR, and later PRs import it. A PR may add code that nothing calls yet when the next PR calls it. That PR still shows the code working, for example with a test that calls it. Each PR carries a functional proof, named in its PR body: a test that drives the change, a command and its output, or a screenshot.
3. **Stack a PR only when every direct path is proven unworkable.** The stacked PR names each path tried and why it failed. Base it on the other PR's branch and follow the last-resort section of `playbooks/shipping.md`. Before any restack, follow [Merge and restack safety](../references/merge-safety.md): capture the affected chain and its remote heads, cancel auto-merge requests and queue membership for that chain, verify the cancellation, and push with `--force-with-lease=refs/heads/<branch>:<captured-remote-head>`. Record each verdict's head SHA, base SHA, base branch, and patch-id, and send a PR whose verdict may not apply to its new base back through verification.

**Reply:** list each PR with its verdict, and each waiting PR with the PR it waits on, in place of what is merge-ready for the operator's click.
