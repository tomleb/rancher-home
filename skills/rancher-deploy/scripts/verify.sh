#!/usr/bin/env bash
# Check that a deployment really runs what was asked for. Prints a report;
# exits non-zero if Rancher isn't reachable.
#
# Usage: verify.sh <name> [expected-rancher-image-tag]
source "$(dirname "$0")/lib.sh"
require docker kubectl curl

NAME=${1:-}; [[ -n $NAME ]] || die "usage: verify.sh <name> [expected-tag]"
EXPECTED=${2:-}
export KUBECONFIG
KUBECONFIG=$(kubeconfig_for "$NAME")
[[ -f $KUBECONFIG ]] || die "no kubeconfig at $KUBECONFIG; was $NAME deployed with deploy.sh?"

echo "rancher pods:"
kubectl -n cattle-system get pods -l app=rancher -o wide
image=$(kubectl -n cattle-system get deploy rancher -o jsonpath='{.spec.template.spec.containers[0].image}')
echo "rancher image: $image"
echo "rancher binary: $(kubectl -n cattle-system exec deploy/rancher -c rancher -- rancher --version 2>/dev/null || echo '?')"
if [[ -n $EXPECTED && $image != *":$EXPECTED" ]]; then
  echo "MISMATCH: expected tag $EXPECTED" >&2
fi

echo
echo "system charts (apps):"
kubectl get apps.catalog.cattle.io -A -o custom-columns=NAMESPACE:.metadata.namespace,NAME:.metadata.name,CHART:.spec.chart.metadata.version,STATUS:.status.summary.state 2>/dev/null || true
echo "rancher-webhook image: $(kubectl -n cattle-system get deploy rancher-webhook -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo 'not deployed yet')"

echo
code=$(rancher_curl "$NAME" -o /dev/null -w '%{http_code}' "$(rancher_api "$NAME")/healthz" || true)
echo "GET /healthz through the load balancer: $code"
[[ $code == 200 ]]
