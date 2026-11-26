#!/usr/bin/env bash
# Build a rancher-webhook image from a rancher/webhook checkout and push it to
# the shared k3d registry. Prints the image reference to use inside clusters.
#
# Usage: build-webhook.sh <webhook-dir> [tag]
# Default tag: <task>-<sha8>[-<hhmmss> if dirty] (never "dev": the webhook's
# scripts/version turns any tag containing "dirty" into "dev").
source "$(dirname "$0")/lib.sh"
require docker git make

DIR=${1:-}; [[ -d $DIR ]] || die "usage: build-webhook.sh <webhook-dir> [tag]"
DIR=$(cd "$DIR" && pwd)
TAG=${2:-}
if [[ -z $TAG ]]; then
  task=$(basename "$(dirname "$DIR")")
  sha=$(git -C "$DIR" rev-parse --short=8 HEAD)
  stamp=
  [[ -z $(git -C "$DIR" status --porcelain --untracked-files=no) ]] || stamp="-$(date +%H%M%S)"
  TAG="$task-$sha$stamp"
fi
[[ $TAG != *dirty* ]] || die "tag must not contain 'dirty'"

log "make image TAG=$TAG"
(cd "$DIR" && TAG=$TAG make image) >&2          # loads rancher/webhook:$TAG
docker tag "rancher/webhook:$TAG" "$REGISTRY_PUSH/rancher/rancher-webhook:$TAG"
docker push -q "$REGISTRY_PUSH/rancher/rancher-webhook:$TAG" >&2

echo "$REGISTRY_IN_CLUSTER/rancher/rancher-webhook:$TAG"
