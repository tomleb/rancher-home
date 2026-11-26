# rancher-home

Home repo for Tom Lebreux's (GitHub: tomleb) Rancher work. Start sessions here.

## Docs

Read a doc only when its trigger applies:

- `docs/glossary.md`: when a Rancher, release or frameworks term is unclear,
  or before explaining one. Use its definitions.
- `docs/environment.md`: before pushing, opening PRs, or calling the GitHub
  API (credentials), and before using docker or k3d (networking, shared
  host).

## Repos

`repos.json` lists every repo with its upstream, Tom's fork, and how it maps
to a release line. Each repo is cloned once as a bare repo under
`$RANCHER_WORKSPACE/.bare/` (default `~/work/.bare/`), with `origin` as the
fork and `upstream` as upstream. `new-task` creates these clones, so don't
clone repos by hand.

To see which branch each repo uses for every supported release line:

```sh
go run ./cmd/new-task lines [repo...]
```

## Working

- All work happens in a task directory created by `new-task`; see the
  `rancher-new-task` skill.
- Push to the fork. Open PRs only when asked, with the `rancher-pr` skill.
- Backports: the `rancher-backport` skill.
- A running Rancher (testing, reproducing): the `rancher-deploy` skill.
- Low disk, or finishing a task that built images or clusters: the
  `docker-host-cleanup` skill.
