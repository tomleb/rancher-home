# rancher-home

Home repo for Tom Lebreux's (GitHub: tomleb) Rancher work. Skills live in
`skills/`. Repos, forks and release-line mappings live in `repos.json`.

## Other repos

Each repo is cloned once, as a bare repo under `$RANCHER_WORKSPACE/.bare/` (default
`~/work/.bare/`), with `origin` set to the fork and `upstream` set to the canonical
repo. Don't clone them by hand: `new-task` creates the bare clones the first time a
repo is used.

- rancher (Rancher server and agent): upstream rancher/rancher, fork tomleb/rancher-rancher. Release branches are `release/vX.Y`.
- steve (Kubernetes API proxy used by Rancher): upstream rancher/steve, fork tomleb/rancher-steve. Branch per Rancher minor, mapped in `VERSION.md` on upstream `main`.
- webhook (Rancher admission webhook): upstream rancher/webhook, fork tomleb/rancher-webhook. Branch per Rancher minor, mapped in `VERSION.md` on upstream `main`.
- wrangler (controller framework): upstream rancher/wrangler, fork tomleb/rancher-wrangler. Not tied to Rancher release lines.

## Starting work

Every piece of work happens in a task directory created by `new-task`; see the
`rancher-new-task` skill. Never commit on a bare clone's branches, and never
reuse another task's directory.

## Conventions

- Push branches to the fork (origin). Open PRs against upstream only when asked.
- Credentials are never committed. Tools read them from `gh auth token` or the
  existing git credential helper.
