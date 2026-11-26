#!/usr/bin/env bash
# Bootstrap a Rancher deployed by deploy.sh: log in with the bootstrap
# password, optionally set a new admin password, set server-url, and mark
# first login done. Writes an admin API token to a file (mode 600) and prints
# its path.
#
# Usage: bootstrap.sh <name> [--password <new>] [--bootstrap-password <p>]
# Already bootstrapped? Pass the current admin password as --bootstrap-password.
source "$(dirname "$0")/lib.sh"
require docker curl jq

NAME=${1:-}; shift || true
[[ -n $NAME ]] || die "usage: bootstrap.sh <name> [--password NEW] [--bootstrap-password P]"
CURRENT=adminadminadmin NEW=
while (( $# )); do
  case $1 in
    --password) NEW=$2; shift 2 ;;
    --bootstrap-password) CURRENT=$2; shift 2 ;;
    *) die "unknown argument $1" ;;
  esac
done
[[ -z $NEW ]] || (( ${#NEW} >= 12 )) || die "Rancher requires passwords of at least 12 characters"

API=$(rancher_api "$NAME")
HOST=$(hostname_for "$NAME")
TOKEN_FILE="$HOME/.kube/k3d-$NAME.rancher-token"
call() { # call <method> <path> [json]
  rancher_curl "$NAME" -X "$1" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
    ${3:+-d "$3"} -w '\n%{http_code}' "$API$2"
}
check() { # check <response-with-code-on-last-line>
  local code=${1##*$'\n'}
  [[ $code == 2* ]] || die "HTTP $code: ${1%$'\n'*}"
}

log "logging in to $HOST"
resp=$(rancher_curl "$NAME" -X POST -H 'Content-Type: application/json' \
  -d "$(jq -n --arg p "$CURRENT" '{username:"admin",password:$p,responseType:"token"}')" \
  "$API/v3-public/localProviders/local?action=login")
token=$(jq -r '.token // empty' <<<"$resp")
[[ -n $token ]] || die "login failed: $(jq -r '.message // .' <<<"$resp"). If Rancher is already bootstrapped, pass the current admin password as --bootstrap-password."

if [[ -n $NEW && $NEW != "$CURRENT" ]]; then
  log "setting the admin password"
  check "$(call POST '/v3/users?action=changepassword' "$(jq -n --arg c "$CURRENT" --arg n "$NEW" '{currentPassword:$c,newPassword:$n}')")"
fi
log "server-url = https://$HOST"
check "$(call PUT /v3/settings/server-url "$(jq -n --arg v "https://$HOST" '{value:$v}')")"
check "$(call PUT /v3/settings/first-login '{"value":"false"}')"

umask 077
echo "$token" > "$TOKEN_FILE"
log "admin token written"
echo "$TOKEN_FILE"
