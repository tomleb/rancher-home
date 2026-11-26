#!/usr/bin/env bash
# Build rancher server and agent images from a rancher/rancher checkout and
# push them to the shared k3d registry. Prints the tag on stdout.
#
# Usage: build-rancher.sh <rancher-dir> [tag]
#
# Default tag: <task>-<sha8>[-<hhmmss> if the tree is dirty]-head, where
# <task> is the task directory name. Every rebuild gets a new tag, so a
# redeploy never reuses a stale cached image on the node, and the `-head`
# suffix makes Rancher treat the build as a dev version.
#
# go.mod replaces pointing at sibling worktrees (e.g. ../steve) are picked
# up by `make quick`; see the skill.
source "$(dirname "$0")/lib.sh"
require docker git make

DIR=${1:-}; [[ -d $DIR ]] || die "usage: build-rancher.sh <rancher-dir> [tag]"
DIR=$(cd "$DIR" && pwd)
TAG=${2:-}
if [[ -z $TAG ]]; then
  task=$(basename "$(dirname "$DIR")")
  sha=$(git -C "$DIR" rev-parse --short=8 HEAD)
  dirty=
  [[ -z $(git -C "$DIR" status --porcelain --untracked-files=no) ]] || dirty="-$(date +%H%M%S)"
  TAG="$task-$sha$dirty-head"
fi

retry() { # go module downloads fail transiently; retrying resumes from cache
  local i
  for i in 1 2 3; do "$@" && return 0; log "attempt $i failed: $*"; done
  return 1
}

for target in server agent; do
  image=rancher; [[ $target == agent ]] && image=rancher-agent
  log "make quick-$target TAG=$TAG"
  (cd "$DIR" && retry env REPO="$REGISTRY_IN_CLUSTER/rancher" TAG="$TAG" PUSH=false make "quick-$target") >&2
  docker tag "$REGISTRY_IN_CLUSTER/rancher/$image:$TAG" "$REGISTRY_PUSH/rancher/$image:$TAG"
  docker push -q "$REGISTRY_PUSH/rancher/$image:$TAG" >&2
done

echo "$TAG"
