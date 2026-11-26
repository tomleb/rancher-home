#!/usr/bin/env bash
# Delete a deployment made by deploy.sh (and any downstream clusters made by
# downstream.sh for it). Leaves the shared registry alone.
#
# Usage: cleanup.sh <name>
source "$(dirname "$0")/lib.sh"
require docker k3d

NAME=${1:-}; [[ -n $NAME ]] || die "usage: cleanup.sh <name>"
NETWORK="$NAME-net"

# remove_network <net>: the shared registry and traefik stay attached to
# networks after their cluster is gone; detach them, then remove the network.
remove_network() {
  local net=$1 c
  docker network inspect "$net" >/dev/null 2>&1 || return 0
  log "removing network $net"
  for c in $(docker network inspect "$net" --format '{{range .Containers}}{{.Name}} {{end}}'); do
    docker network disconnect -f "$net" "$c" >/dev/null 2>&1 || true
  done
  for _ in $(seq 20); do
    docker network rm "$net" >/dev/null 2>&1 && return 0
    sleep 1
  done
  die "network $net still has endpoints"
}

# Downstream clusters are labelled with the Rancher deployment they belong to.
for ds in $(docker ps -a --filter "label=rancher-deploy.upstream=$NAME" --format '{{.Label "k3d.cluster"}}' | sort -u); do
  log "deleting downstream cluster k3d-$ds"
  k3d cluster delete "$ds" || true
  rm -f "$(kubeconfig_for "$ds")"
  remove_network "k3d-$ds"
done

log "deleting cluster k3d-$NAME"
k3d cluster delete "$NAME" || true
rm -f "$(kubeconfig_for "$NAME")" "$HOME/.kube/k3d-$NAME.rancher-token"
remove_network "$NETWORK"
log "done"
