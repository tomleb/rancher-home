---
name: rancher-backport
description: Backport (or forward-port) a merged PR to other Rancher release lines — find the component and source line, resolve each target line's branch, create the backport issues, cherry-pick in one task per line, validate, then open one PR per branch. Use when given a PR URL to backport, or asked to port a change to "all supported branches" of rancher/rancher or a frameworks component.
---

# Backport a PR

Input: a merged PR URL. Optional: the target lines. By default the targets are
every supported line older than the PR's own line.

## 1. Find the source and targets

1. Read the PR:
   ```sh
   gh pr view <url> --json number,title,baseRefName,state,mergeCommit,commits,body
   ```
   It must be merged. The repo is the component, and `baseRefName` is the
   source branch.
2. Print each supported line's branch for that repo. Run this in rancher-home:
   ```sh
   go run ./cmd/new-task lines <repo>
   ```
   The row whose branch equals `baseRefName` is the source line. The targets
   are the rows below it (or the lines Tom named). A `-` means the repo has no
   branch for that line, so skip it and say so.
3. Leave out any target that already has the change, either through an
   existing backport PR (open or merged), or because the target branch was cut
   after the PR merged:
   ```sh
   gh pr list -R rancher/<repo> --state all --search "<original title> in:title" --json number,title,baseRefName,state
   git -C $RANCHER_WORKSPACE/.bare/<repo>.git merge-base --is-ancestor <sha> upstream/<target>
   ```
   A merged backport is a new commit with a different SHA, so the ancestor
   check alone doesn't catch it. Check both.

Show Tom the plan as a table before changing anything:

```
line   branch          commits to pick   existing PR
v2.15  release/v0.11   <sha> <sha>       -
```

## 2. Backport issues

Each backport PR's body starts with the backport issue for its line. On
rancher/rancher, someone creates these by commenting `/backport <milestone>` on
the original issue (e.g. `/backport v2.15.4`). The `port-issue.yml` workflow
then opens `[backport v2.15] <title>` linked to that milestone.

Look for existing backport issues first:
`gh search issues --repo rancher/rancher "[backport v2.15]" "<title words>" in:title`.
Don't post `/backport` comments yourself. Ask Tom which milestones to use, or
ask him to post them.

## 3. Port, one task per line

For each target line:

```sh
go run ./cmd/new-task -line <line> backport-<repo>-<pr>-<line> <repo>
cd $RANCHER_WORKSPACE/backport-<repo>-<pr>-<line>/<repo>
git cherry-pick -x <sha>...
```

Which commits to pick:
- Squash-merged PR (the usual case): pick `mergeCommit`, the single commit on
  the source branch.
- PR merged with a merge commit: pick the PR's `commits` in order.
- If the PR came in through a dependency bump (e.g. "Bump steve to vX" in
  rancher/rancher), backport the fix commits in the dependency's compare range
  instead, in the dependency's repo: `gh api repos/rancher/<dep>/compare/<old>...<new>`.

Leave no trace of Claude or any AI tool in commits or PRs (see "No traces of
Claude" in `rancher-pr`). `git cherry-pick -x` keeps the original message, so
check it, and for manual ports write the commit message without any
`Co-Authored-By` trailer or attribution line.

When a cherry-pick conflicts because the code has diverged (a file moved or was
restructured, a delete/modify conflict), abort it. Then reapply the change by
hand onto the target branch's own structure, keeping that branch's existing
abstractions. Port the tests the same way, dropping cases for features the
target doesn't have. In the commit message, reference the original SHA and say
why it wasn't a straight cherry-pick. After a manual port, search the whole
touched files for leftovers of anything the change renamed.

## 4. Validate each line

- Build the whole module, not just the touched package: `go build ./...`.
  Build every test tree the change touched, e.g.
  `go build ./tests/integration/...`.
- Run the tests of every touched package, plus the ones the PR added.
- A ported test can compile and still test the wrong thing. Options and
  feature flags that are default-on in the source branch may still exist and
  default to off in the target. When a ported test fails on assertions, diff
  the test setup and options between the source and target branches, and copy
  how sibling tests on the target set those options.
- If the port needs a later commit that the PR didn't include (e.g. a test
  helper added by a separate PR), don't decide alone. Offer Tom the options:
  backport that prerequisite as a leading commit, trim the dependency from the
  ported code, or add a minimal shim.

Record the commands and their results. They go in each PR's `## Testing`.

## 5. Open the PRs

Use `rancher-pr` once per line: push from that line's task worktree, base on
that line's branch, title per `rancher-pr` (the repo's own backport form), and start the body with that line's
backport issue. Keep the original PR's framing. If it avoided describing a
security issue in detail, so do the backports.

Report one row per line: line, branch, PR, cherry-pick clean or manual,
validation result.
