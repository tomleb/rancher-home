#!/usr/bin/env bash
# Create a k3d cluster and import it into a Rancher deployed by deploy.sh and
# bootstrapped by bootstrap.sh. The downstream cluster reaches Rancher over
# Rancher's own docker network (not the public hostname or the shared
# traefik), so it works whatever state the public certificate is in.
#
# Usage: downstream.sh <rancher-name> <downstream-name> [--k8s vX.Y.Z]
source "$(dirname "$0")/lib.sh"
require docker k3d kubectl curl jq

UP=${1:-} DS=${2:-}
[[ -n $UP && -n $DS ]] || die "usage: downstream.sh <rancher-name> <downstream-name> [--k8s V]"
shift 2
check_name "$DS"
K8S=$DEFAULT_K8S_VERSION
while (( $# )); do
  case $1 in
    --k8s) K8S=$2; shift 2 ;;
    *) die "unknown argument $1" ;;
  esac
done

TOKEN_FILE="$HOME/.kube/k3d-$UP.rancher-token"
[[ -f $TOKEN_FILE ]] || die "no token for $UP; run bootstrap.sh $UP first"
token=$(<"$TOKEN_FILE")
API=$(rancher_api "$UP")
HOST=$(hostname_for "$UP")
call() { # call <method> <path> [json] -> body; dies on non-2xx
  local resp code
  resp=$(rancher_curl "$UP" -X "$1" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
    ${3:+-d "$3"} -w '\n%{http_code}' "$API$2")
  code=${resp##*$'\n'}
  [[ $code == 2* ]] || die "$1 $2: HTTP $code: ${resp%$'\n'*}"
  echo "${resp%$'\n'*}"
}

# The agent verifies Rancher's certificate against the system store (the
# ingress serves Rancher's own self-signed cert, so pinning its CA checksum
# would also work, but system-store keeps the generated manifest usable
# as-is). Must be set before the cluster is created.
log "agent-tls-mode = system-store"
call PUT /v3/settings/agent-tls-mode '{"value":"system-store"}' >/dev/null

if k3d cluster get "$DS" >/dev/null 2>&1; then
  log "cluster k3d-$DS exists, reusing"
else
  log "creating downstream cluster k3d-$DS (k3s $K8S)"
  k3d cluster create "$DS" --image "rancher/k3s:${K8S}-k3s1" --no-lb \
    --registry-use "$REGISTRY_IN_CLUSTER" \
    "${K3S_DISK_ARGS[@]}" \
    --runtime-label "rancher-deploy.upstream=$UP@server:*"
fi
DS_KC=$(write_kubeconfig "$DS" "k3d-$DS-server-0")

# Put the downstream node on Rancher's network and make the Rancher hostname
# resolve to Rancher's load balancer there.
docker network connect "$UP-net" "k3d-$DS-server-0" 2>/dev/null || true
LB_IP=$(docker inspect "k3d-$UP-serverlb" --format "{{(index .NetworkSettings.Networks \"$UP-net\").IPAddress}}")
log "$HOST -> $LB_IP inside k3d-$DS"
KUBECONFIG=$DS_KC kubectl -n kube-system create configmap coredns-custom \
  --from-literal=rancher.server="$(printf '%s:53 {\n  hosts {\n    %s %s\n  }\n}\n' "$HOST" "$LB_IP" "$HOST")" \
  --dry-run=client -o yaml | KUBECONFIG=$DS_KC kubectl apply -f - >/dev/null
KUBECONFIG=$DS_KC kubectl -n kube-system rollout restart deploy/coredns >/dev/null
KUBECONFIG=$DS_KC kubectl -n kube-system rollout status deploy/coredns --timeout=2m >&2

id=$(call GET "/v3/clusters?name=$DS" | jq -r '.data[0].id // empty')
if [[ -z $id ]]; then
  log "registering cluster $DS in Rancher"
  id=$(call POST /v3/clusters "$(jq -n --arg n "$DS" '{type:"cluster",name:$n}')" | jq -r .id)
fi
log "cluster id $id"

crt=$(call GET "/v3/clusterregistrationtokens?clusterId=$id" | jq -r '.data[0].id // empty')
[[ -n $crt ]] || crt=$(call POST /v3/clusterregistrationtokens "$(jq -n --arg c "$id" '{type:"clusterRegistrationToken",clusterId:$c}')" | jq -r .id)
manifest_url=
for _ in $(seq 30); do
  manifest_url=$(call GET "/v3/clusterregistrationtokens/$crt" | jq -r '.manifestUrl // empty')
  [[ -n $manifest_url ]] && break
  sleep 2
done
[[ -n $manifest_url ]] || die "registration token $crt never got a manifestUrl"

log "applying the import manifest"
# manifestUrl uses server-url (port 443 on the public hostname); fetch it
# through the load balancer's published port instead.
rancher_curl "$UP" "${manifest_url/$HOST/$HOST:$(rancher_port "$UP")}" | KUBECONFIG=$DS_KC kubectl apply -f - >&2

log "waiting for the cluster to be Ready in Rancher"
for _ in $(seq 60); do
  state=$(call GET "/v3/clusters/$id" | jq -r .state)
  [[ $state == active ]] && break
  sleep 5
done
nodes=$(rancher_curl "$UP" -H "Authorization: Bearer $token" "$API/k8s/clusters/$id/api/v1/nodes" | jq -r '.items | length' 2>/dev/null || echo 0)
echo "cluster $DS ($id): state=$state, nodes through Rancher's proxy: $nodes"
echo "kubeconfig: export KUBECONFIG=$DS_KC"
[[ $state == active && $nodes -ge 1 ]]
