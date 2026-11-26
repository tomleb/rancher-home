#!/usr/bin/env bash
# Deploy Rancher into a new (or existing) k3d cluster. Idempotent: re-running
# with the same NAME reuses the network, registry and cluster, and runs
# `helm upgrade` on Rancher (use that to change images).
#
# Usage:
#   deploy.sh <name> --chart-version <x.y.z> [--channel stable|latest]   # released Rancher
#   deploy.sh <name> --rancher-dir <dir> --tag <image-tag>               # dev build
# Options:
#   --k8s <vX.Y.Z>          k3s version (default: see lib.sh); must fit the chart's kubeVersion
#   --webhook-image <ref>   run this rancher-webhook image in the local cluster
#   --bootstrap-password <p>  (default adminadminadmin; Rancher needs >= 12 chars)
#
# Dev builds expect the images already pushed with build-rancher.sh.
source "$(dirname "$0")/lib.sh"
require docker k3d helm kubectl

NAME=${1:-}; shift || true
[[ -n $NAME && $NAME != -* ]] || die "usage: deploy.sh <name> (--chart-version V | --rancher-dir D --tag T) [options]"
check_name "$NAME"

CHART_VERSION='' CHANNEL=stable RANCHER_DIR='' TAG='' K8S=$DEFAULT_K8S_VERSION
WEBHOOK_IMAGE='' BOOTSTRAP_PASSWORD=adminadminadmin
while (( $# )); do
  case $1 in
    --chart-version) CHART_VERSION=$2; shift 2 ;;
    --channel) CHANNEL=$2; shift 2 ;;
    --rancher-dir) RANCHER_DIR=$2; shift 2 ;;
    --tag) TAG=$2; shift 2 ;;
    --k8s) K8S=$2; shift 2 ;;
    --webhook-image) WEBHOOK_IMAGE=$2; shift 2 ;;
    --bootstrap-password) BOOTSTRAP_PASSWORD=$2; shift 2 ;;
    *) die "unknown argument $1" ;;
  esac
done
if [[ -n $CHART_VERSION ]]; then
  [[ -z $RANCHER_DIR && -z $TAG ]] || die "--chart-version and --rancher-dir/--tag are exclusive"
else
  [[ -n $RANCHER_DIR && -n $TAG ]] || die "need --chart-version, or both --rancher-dir and --tag"
  [[ -f $RANCHER_DIR/chart/Chart.yaml ]] || die "$RANCHER_DIR is not a rancher/rancher checkout"
fi
(( ${#BOOTSTRAP_PASSWORD} >= 12 )) || die "bootstrap password must be at least 12 characters"

HOST=$(hostname_for "$NAME")
NETWORK="$NAME-net"
ROUTER=$NAME

log "network $NETWORK"
# The label makes the shared traefik join the network automatically.
docker network inspect "$NETWORK" >/dev/null 2>&1 \
  || docker network create "$NETWORK" --label docker-network-autoconnect.target=proxy >/dev/null

ensure_registry

if k3d cluster get "$NAME" >/dev/null 2>&1; then
  log "cluster k3d-$NAME exists, reusing"
else
  log "creating cluster k3d-$NAME (k3s $K8S)"
  k3d cluster create "$NAME" --image "rancher/k3s:${K8S}-k3s1" --network "$NETWORK" \
    -p 80@loadbalancer -p 443@loadbalancer \
    --registry-use "$REGISTRY_IN_CLUSTER" \
    "${K3S_DISK_ARGS[@]}" \
    --runtime-label traefik.enable=true@loadbalancer \
    --runtime-label "traefik.docker.network=$NETWORK@loadbalancer" \
    --runtime-label "traefik.http.routers.$ROUTER.rule=Host(\`$HOST\`)@loadbalancer" \
    --runtime-label "traefik.http.routers.$ROUTER.entrypoints=websecure@loadbalancer" \
    --runtime-label "traefik.http.services.$ROUTER.loadbalancer.server.port=443@loadbalancer" \
    --runtime-label "traefik.http.services.$ROUTER.loadbalancer.server.scheme=https@loadbalancer" \
    --runtime-label "traefik.http.services.$ROUTER.loadbalancer.serversTransport=myinsecuretransport\\@file@loadbalancer"
fi

KUBECONFIG=$(write_kubeconfig "$NAME" "k3d-$NAME-serverlb")
export KUBECONFIG

log "cert-manager $CERT_MANAGER_VERSION"
for i in 1 2 3 4 5; do
  helm upgrade --install cert-manager oci://quay.io/jetstack/charts/cert-manager \
    --version "$CERT_MANAGER_VERSION" --namespace cert-manager --create-namespace \
    --set crds.enabled=true --wait && break
  (( i == 5 )) && die "cert-manager install failed 5 times"
  log "cert-manager install failed (attempt $i), retrying in 10s"; sleep 10
done

scratch=$(mktemp -d); trap 'rm -rf "$scratch"' EXIT
HELM_ARGS=(
  --namespace cattle-system --create-namespace
  --set hostname="$HOST" --set replicas=1
  --set bootstrapPassword="$BOOTSTRAP_PASSWORD"
  --wait --timeout 10m
)
if [[ -n $WEBHOOK_IMAGE ]]; then
  # The rancher chart copies .Values.webhook into the rancher-config
  # ConfigMap, whose rancher-webhook values override everything else Rancher
  # passes to the webhook system chart.
  printf 'webhook:\n  image:\n    repository: %s\n    tag: %s\n' "${WEBHOOK_IMAGE%:*}" "${WEBHOOK_IMAGE##*:}" > "$scratch/webhook.yaml"
  HELM_ARGS+=(-f "$scratch/webhook.yaml")
fi

if [[ -n $CHART_VERSION ]]; then
  log "Rancher $CHART_VERSION from the $CHANNEL channel"
  helm repo add "rancher-$CHANNEL" "https://releases.rancher.com/server-charts/$CHANNEL" >/dev/null 2>&1 || true
  helm repo update "rancher-$CHANNEL" >/dev/null
  helm upgrade --install rancher "rancher-$CHANNEL/rancher" --version "$CHART_VERSION" "${HELM_ARGS[@]}"
else
  log "Rancher dev chart from $RANCHER_DIR, image tag $TAG"
  # Template a scratch copy of chart/ the same way dev-scripts/prepare-chart
  # does. prepare-chart itself no-ops on a dirty tree, and dev trees are dirty.
  cp -r "$RANCHER_DIR/chart" "$scratch/chart"
  # Chart versions must be semver; image tags usually aren't.
  chart_version="0.0.1-$(tr -c 'a-zA-Z0-9\n' '-' <<<"$TAG" | sed 's/-*$//')"
  shell_image=$(awk '$1 == "defaultShellVersion:" {print $2}' "$RANCHER_DIR/build.yaml")
  sed -i -e "s/%VERSION%/$chart_version/g" -e "s/%APP_VERSION%/$TAG/g" "$scratch/chart/Chart.yaml"
  sed -i -e "s@%POST_DELETE_IMAGE_NAME%@${shell_image%:*}@g" -e "s/%POST_DELETE_IMAGE_TAG%/${shell_image##*:}/g" \
         -e "s@%PRE_UPGRADE_IMAGE_NAME%@${shell_image%:*}@g" -e "s/%PRE_UPGRADE_IMAGE_TAG%/${shell_image##*:}/g" \
         "$scratch/chart/values.yaml"
  helm package "$scratch/chart" -d "$scratch" >/dev/null
  helm upgrade --install rancher "$scratch"/rancher-*.tgz "${HELM_ARGS[@]}" \
    --set image.repository="$REGISTRY_IN_CLUSTER/rancher/rancher" --set image.tag="$TAG"
fi

kubectl -n cattle-system rollout status deploy/rancher --timeout=5m >&2

cat <<EOF

Rancher is up.
  URL:         https://$HOST   (password: $BOOTSTRAP_PASSWORD until bootstrapped)
  kubeconfig:  export KUBECONFIG=$KUBECONFIG
  API from here (bypasses traefik): $(rancher_api "$NAME")  with  curl --resolve $HOST:$(rancher_port "$NAME"):$(bridge_gateway)
Verify with verify.sh $NAME before reporting it deployed.
EOF
