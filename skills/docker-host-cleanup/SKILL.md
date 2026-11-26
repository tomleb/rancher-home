---
name: docker-host-cleanup
description: Check and free disk on the shared docker host — stopped containers, unused images, build cache, leftover k3d clusters, test images in the k3d registry — without touching volumes or anything still running. Use when the host disk is above ~90%, when a build fails for lack of space, when k3d nodes get a disk-pressure taint, or when finishing a task that built images or created clusters.
---

# Clean up the docker host

The docker host is shared with Tom's own services, and its disk is usually
close to full. Its biggest user is a volume holding his data. Cleanup must
free space from **our** leftovers only.

## Rules

- **Never remove volumes.** No `--volumes`, no `docker volume prune` or
  `rm`. Volumes hold Tom's data (e.g. `audit-to-graph_clickhouse_data`), and
  anonymous volumes can't be told apart from his. If a volume looks like ours
  and is large, report it and ask.
- **Never stop or remove a running container you didn't start**, including
  k3d clusters and buildx builders. Ask first, and say what it is and how big.
- `docker system prune -af` (no `--volumes`) is **pre-approved** whenever the
  disk is above ~90% or something failed for lack of space. It only removes
  stopped containers, unused networks, images no container uses, and build
  cache.

## Steps

1. **See what's using space:**
   ```sh
   scripts/disk-report.sh
   ```
   It's read-only. It prints the host disk, docker's usage by type, stopped
   containers, k3d clusters, buildx builders, and volumes over 100MB.

2. **Remove our finished deployments.** Every k3d cluster we made for a task
   that's done goes through `rancher-deploy`'s
   `scripts/cleanup.sh <name>`, which also removes its downstream clusters,
   network and kubeconfig. For clusters you didn't make (another session's,
   or Tom's), list them and ask.

3. **Remove test images from the k3d registry:**
   ```sh
   rancher-deploy/scripts/prune-images.sh unused         # dry run
   rancher-deploy/scripts/prune-images.sh unused --yes   # remove
   ```
   Builds push every image twice: to the registry, and as two names in the
   host's image store. This removes both copies of every tag no running
   cluster uses. Use `rm <tag>...` instead to remove specific tags. Ask before
   removing tags from other tasks that are still in progress.

4. **Prune docker:**
   ```sh
   docker system prune -af
   ```

5. **Check again** with `scripts/disk-report.sh`, and report a before/after
   line of free space on the host.

## If that isn't enough

Report the largest remaining users from `disk-report.sh` and ask Tom. Don't
remove anything else on your own. Likely candidates:
- buildx `docker-container` builders (containers named
  `buildx_buildkit_<builder>0`): their cache lives in a
  `buildx_buildkit_<builder>0_state` volume, which `docker system prune`
  doesn't touch. Remove with `docker buildx rm <builder>` once Tom confirms
  it's unused. A builder that `docker buildx ls` doesn't show was created
  from another client: remove its container and volume by name, still only
  with Tom's OK.
- named volumes that look like build caches (e.g. go module caches).
- k3d clusters left over from earlier sessions.

## After pruning

If a k3d node still has the `node.kubernetes.io/disk-pressure` taint once
there's free space again, restart it: `docker restart k3d-<cluster>-server-0`.
Then check `kubectl describe node | grep Taints`.
