# rancher-home

Home repo for Rancher work: shared agent instructions, skills, and the
`new-task` tool that sets up multi-repo task workspaces.

## Layout

```
AGENTS.md          instructions for agents, with a table of contents of docs/
CLAUDE.md          points Claude Code at AGENTS.md
repos.json         repos, their forks, and how each maps to a Rancher release line
cmd/new-task/      creates task workspaces (Go, standard library only)
docs/              shared docs: glossary, environment
skills/            agent skills, one directory each
```

## Workspace

`new-task` manages a workspace directory (default `~/work`, or
`$RANCHER_WORKSPACE`):

```
~/work/
  .bare/<repo>.git        one bare clone per repo; origin = your fork, upstream = rancher
  <task>/                 one directory per task
    AGENTS.md             generated: release line and base branch of each repo
    CLAUDE.md -> AGENTS.md
    <repo>/               git worktree on branch <task>
```

## Starting a task

```sh
go run ./cmd/new-task -line v2.16 steve-fix-foo rancher steve
```

That checks out `rancher` from `upstream/release/v2.16` and `steve` from the
steve branch that its `VERSION.md` maps to Rancher v2.16, both on a new branch
`steve-fix-foo`. Leave out `-line` to work on the development line (`main`).
Run it again with the same task name to add repos to an existing task.

`git push` in a task worktree pushes the task branch to your fork.

To see the branch of each repo for every supported release line (the release
branches listed in rancher/rancher's `.github/renovate.json`):

```sh
go run ./cmd/new-task lines [repo...]
```

Private forks are fetched with your normal git credentials (for GitHub,
`gh auth setup-git` is enough).

## Adding a repo

Add an entry to `repos.json`. `branch.strategy` is one of:

- `release-branch`: `release/<line>`, as in rancher/rancher.
- `version-md`: look the line up in the `column` of the table in the repo's
  `VERSION.md` on upstream `main`.
- `main`: always `main`; the repo does not follow Rancher release lines.

## Using the skills

- Hermes: add `skills/` to `skills.external_dirs` in its config.
- Claude Code: `ln -s "$PWD/skills" ~/.claude/skills`.
