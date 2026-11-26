#!/usr/bin/env bash
# Report what uses disk on the docker host, from most to least reclaimable.
# Read-only: it never removes anything.
#
# Usage: disk-report.sh
set -euo pipefail

echo "== docker host disk"
docker run --rm -v /:/host alpine df -h /host | awk 'NR==2 {print $3 " used of " $2 " (" $5 "), " $4 " free"}'

echo
echo "== docker usage by type (RECLAIMABLE = not used by any container)"
docker system df

echo
echo "== stopped containers"
docker ps -a --filter status=exited --filter status=created --filter status=dead \
  --format '{{.Names}}\t{{.Status}}\t{{.Image}}'

echo
echo "== k3d clusters (each holds its own image cache)"
for c in $(docker ps -a --filter label=k3d.role=server --format '{{.Names}}'); do
  printf '%s\tcluster=%s\t%s\n' "$c" \
    "$(docker inspect "$c" --format '{{index .Config.Labels "k3d.cluster"}}')" \
    "$(docker inspect "$c" --format '{{.State.Status}}, created {{.Created}}' | cut -c1-40)"
done

echo
echo "== buildx builders (docker-container builders keep their own cache volume)"
docker ps -a --filter name=buildx_buildkit_ --format '{{.Names}}\t{{.Status}}'

echo
echo "== volumes over 100MB (NOT pruned by this skill; name the owner before touching one)"
docker system df -v 2>/dev/null \
  | awk '/^Local Volumes space usage/{f=1; getline; next} /^Build cache usage/{f=0} f && NF==3' \
  | awk '{
      s=$3; m=1
      if (s ~ /GB$/) m=1024; else if (s ~ /MB$/) m=1; else if (s ~ /kB$/) m=1/1024; else m=0
      sub(/[a-zA-Z]+$/, "", s)
      if (s*m >= 100) printf "%-70s links=%s  %s\n", $1, $2, $3
    }' | sort -k3 -h -r
