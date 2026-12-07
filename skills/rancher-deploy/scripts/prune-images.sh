#!/usr/bin/env bash
# Free disk used by test builds, in both places an image lives: the docker
# host's image store and the shared k3d registry (rancher/rancher*,
# rancher/rancher-webhook images pushed by build-*.sh).
#
# Usage:
#   prune-images.sh list                 show registry tags, what uses them, and disk usage
#   prune-images.sh rm <tag>...          remove these tags from the registry and the host
#   prune-images.sh unused [--yes]       remove every registry tag no k3d cluster is running
#
# Without --yes, `unused` only prints what it would remove. A tag in use by
# a running cluster is never removed. Afterwards the registry is
# garbage-collected (briefly restarted) to actually free the blobs.
source "$(dirname "$0")/lib.sh"
require docker curl jq

REGISTRY_CONTAINER="k3d-$REGISTRY_NAME"
REGISTRY_URL="http://$(bridge_gateway):$REGISTRY_PORT"
REPOS_DIR=/var/lib/registry/docker/registry/v2/repositories

# repos: every repository in the registry.
repos() { curl -sf "$REGISTRY_URL/v2/_catalog?n=1000" | jq -r '.repositories[]'; }
# tags <repo>
tags() { curl -sf "$REGISTRY_URL/v2/$1/tags/list" | jq -r '(.tags // [])[]'; }

# in_use: image refs (registry-relative "repo:tag") running in any k3d cluster.
in_use() {
  local c
  for c in $(docker ps --filter label=k3d.role=server --format '{{.Names}}'); do
    docker exec "$c" crictl ps -o json 2>/dev/null \
      | jq -r '.containers[].image.image' \
      | sed -n "s#^$REGISTRY_IN_CLUSTER/##p"
  done | sort -u
}

# rm_tag <repo> <tag>: drop the tag from the registry and the host's copies.
# The registry runs without delete enabled, so the tag's link is removed
# from storage directly; garbage-collect then frees unreferenced blobs.
rm_tag() {
  local repo=$1 tag=$2
  docker exec "$REGISTRY_CONTAINER" rm -rf "$REPOS_DIR/$repo/_manifests/tags/$tag"
  docker image rm "$REGISTRY_IN_CLUSTER/$repo:$tag" "$REGISTRY_PUSH/$repo:$tag" >/dev/null 2>&1 || true
  echo "removed $repo:$tag"
}

gc() {
  log "garbage-collecting the registry"
  docker exec "$REGISTRY_CONTAINER" registry garbage-collect --delete-untagged /etc/docker/registry/config.yml >/dev/null 2>&1
  # The registry caches blob descriptors in memory; restart so deleted
  # blobs aren't served from the cache.
  docker restart "$REGISTRY_CONTAINER" >/dev/null
  usage
}

usage() {
  echo "registry storage: $(docker exec "$REGISTRY_CONTAINER" du -sh /var/lib/registry | cut -f1)"
  docker run --rm -v /:/host alpine df -h /host | awk 'NR==2 {print "docker host disk: " $3 " used of " $2 " (" $5 ")"}'
}

cmd=${1:-}; shift || true
case $cmd in
  list)
    used=$(in_use)
    for repo in $(repos); do
      for tag in $(tags "$repo"); do
        state=unused; grep -qxF "$repo:$tag" <<<"$used" && state="IN USE"
        printf '%-8s %s:%s\n' "$state" "$repo" "$tag"
      done
    done
    usage
    ;;
  rm)
    (( $# )) || die "usage: prune-images.sh rm <tag>..."
    used=$(in_use)
    for tag in "$@"; do
      found=0
      for repo in $(repos); do
        tags "$repo" | grep -qxF "$tag" || continue
        found=1
        if grep -qxF "$repo:$tag" <<<"$used"; then
          echo "skipped $repo:$tag (in use by a running cluster)"
        else
          rm_tag "$repo" "$tag"
        fi
      done
      (( found )) || echo "no repository has tag $tag"
    done
    gc
    ;;
  unused)
    yes=0; [[ ${1:-} == --yes ]] && yes=1
    used=$(in_use)
    victims=()
    for repo in $(repos); do
      for tag in $(tags "$repo"); do
        grep -qxF "$repo:$tag" <<<"$used" || victims+=("$repo:$tag")
      done
    done
    (( ${#victims[@]} )) || { echo "nothing unused"; exit 0; }
    printf 'unused: %s\n' "${victims[@]}"
    (( yes )) || { echo "(dry run; pass --yes to remove)"; exit 0; }
    for v in "${victims[@]}"; do rm_tag "${v%:*}" "${v##*:}"; done
    gc
    ;;
  *) die "usage: prune-images.sh list | rm <tag>... | unused [--yes]" ;;
esac
