---
name: rancher-new-task
description: Create a task workspace with git worktrees of rancher, steve, webhook, wrangler (or any repo in rancher-home's repos.json) at the branches matching a Rancher release line. Use whenever starting new work on Rancher repos, e.g. "make changes to steve for rancher 2.16".
---

# Start a Rancher task

Use `new-task` from the rancher-home repo. Don't work out release branches by hand.
The tool reads each repo's mapping from `repos.json` (and `VERSION.md` on upstream
`main` where configured).

## Steps

1. Pick the task name. It becomes the directory name and the branch name in every
   repo. Use short kebab-case that includes the release line when there is one,
   e.g. `steve-2.16-watch-fix`.
2. Pick the release line: `vX.Y` for a released Rancher minor; leave it out for the
   development line (everything on `main`).
3. Run it from the rancher-home repo:
   ```sh
   go run ./cmd/new-task -line v2.16 <task> rancher steve
   ```
   It prints each repo's worktree path and base branch.
4. Work in `$RANCHER_WORKSPACE/<task>/` (default `~/work/<task>/`). Read its
   generated `AGENTS.md`, which lists each repo's base branch, fork and upstream.
5. Need another repo later? Re-run with the same task name, the same `-line`, and
   the extra repo.

## Pitfalls

- Re-running with a different `-line` for an existing task fails on purpose, so a
  task never mixes release lines. Create a new task instead.
- "no row with ..." means that line isn't listed in the repo's `VERSION.md` on
  upstream `main`. It may be unsupported, or the table hasn't been updated yet.
  Ask before picking a branch by hand.
- Repos with strategy `main` (e.g. wrangler) are always based on `main`, whatever
  the line. If the task needs a wrangler release branch, create that worktree by
  hand from `.bare/wrangler.git`.
- Fetching a private fork needs working git credentials (`gh auth status`).
