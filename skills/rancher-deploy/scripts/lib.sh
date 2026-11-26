#!/usr/bin/env bash
# Shared helpers for the rancher-deploy scripts. Source it, don't run it.
# shellcheck disable=SC2034  # variables are used by the scripts sourcing this
#
# Every deployment is named by a short NAME (k3d cluster name). From it:
#   cluster   k3d-<NAME>                  network  <NAME>-net
#   hostname  <NAME>.cattle.tomlebreux.com
#   kubeconfig $HOME/.kube/k3d-<NAME>.yaml (one file per cluster, never the shared one)

set -euo pipefail

REGISTRY_NAME=rancher-registry        # k3d prefixes it: k3d-rancher-registry
REGISTRY_PORT=5005
# Image references used *inside* clusters (resolvable on k3d networks).
REGISTRY_IN_CLUSTER="k3d-${REGISTRY_NAME}:${REGISTRY_PORT}"
# Push target from this machine: the registry's published port on the docker
# host. An IP literal, because the docker daemon can't resolve k3d names.
REGISTRY_PUSH="127.0.0.1:${REGISTRY_PORT}"
DOMAIN=cattle.tomlebreux.com
DEFAULT_K8S_VERSION=v1.35.10
CERT_MANAGER_VERSION=v1.19.1
# kubelet args so the node doesn't taint itself with disk-pressure on the
# (often nearly full) shared docker host.
K3S_DISK_ARGS=(
  --k3s-arg "--kubelet-arg=eviction-hard=imagefs.available<1%,nodefs.available<1%@server:*"
  --k3s-arg "--kubelet-arg=image-gc-high-threshold=100@server:*"
  --k3s-arg "--kubelet-arg=image-gc-low-threshold=99@server:*"
)

log() { printf '== %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

require() {
  for bin in "$@"; do
    command -v "$bin" >/dev/null 2>&1 || die "'$bin' not found on PATH"
  done
}

check_name() {
  local name=$1
  [[ $name =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || die "name '$name' must be lowercase letters, digits and dashes"
  (( ${#name} <= 32 )) || die "name '$name' is longer than 32 characters (k3d limit)"
}

hostname_for() { echo "$1.$DOMAIN"; }
kubeconfig_for() { echo "$HOME/.kube/k3d-$1.yaml"; }

bridge_gateway() {
  docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}'
}

# published_port <container> <container-port/proto>
published_port() {
  docker inspect "$1" --format "{{(index (index .NetworkSettings.Ports \"$2\") 0).HostPort}}"
}

ensure_registry() {
  if k3d registry list "k3d-$REGISTRY_NAME" >/dev/null 2>&1; then
    log "registry k3d-$REGISTRY_NAME exists"
  else
    log "creating registry k3d-$REGISTRY_NAME on port $REGISTRY_PORT"
    k3d registry create "$REGISTRY_NAME" --port "$REGISTRY_PORT"
  fi
}

# write_kubeconfig <name> <api-container>
# Writes a kubeconfig for the cluster that works from this machine: the k3d
# default (https://0.0.0.0:<port>) points at our own loopback, not the docker
# host's, so use the bridge gateway and keep 0.0.0.0 (in k3d's cert SANs) as
# the TLS server name.
write_kubeconfig() {
  local name=$1 api_container=$2 kc port
  kc=$(kubeconfig_for "$name")
  mkdir -p "$(dirname "$kc")"
  k3d kubeconfig get "$name" > "$kc"
  chmod 600 "$kc"
  port=$(published_port "$api_container" 6443/tcp)
  KUBECONFIG=$kc kubectl config set-cluster "k3d-$name" --server="https://$(bridge_gateway):$port" >/dev/null
  KUBECONFIG=$kc kubectl config set-cluster "k3d-$name" --tls-server-name=0.0.0.0 >/dev/null
  KUBECONFIG=$kc kubectl get nodes >&2
  echo "$kc"
}

# rancher_curl <name> <curl args...>: talk to Rancher's ingress through the
# k3d load balancer's published 443 port, bypassing the shared traefik (and
# its certificate). URLs must use https://<hostname>:$RANCHER_PORT.
rancher_port() { published_port "k3d-$1-serverlb" 443/tcp; }
rancher_curl() {
  local name=$1; shift
  local host port
  host=$(hostname_for "$name")
  port=$(rancher_port "$name")
  curl -sSk --resolve "$host:$port:$(bridge_gateway)" "$@"
}
rancher_api() { echo "https://$(hostname_for "$1"):$(rancher_port "$1")"; }
