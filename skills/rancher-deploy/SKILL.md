---
name: rancher-deploy
description: Deploy Rancher for testing — a released version or a dev build from a task's worktrees, with custom rancher and rancher-webhook images — into a local k3d cluster, then bootstrap it, add downstream clusters, verify what's running, and clean up. Use whenever a task needs a running Rancher (testing a change, reproducing an issue, checking a release).
---

# Deploy Rancher

Scripts in `scripts/` do the work. Each is idempotent and safe to re-run. Every
deployment has a short **name** (lowercase, ≤ 32 characters), which becomes:

```
k3d cluster   k3d-<name>
hostname      <name>.cattle.tomlebreux.com
kubeconfig    ~/.kube/k3d-<name>.yaml     (always pass this; never use the shared kubeconfig)
admin token   ~/.kube/k3d-<name>.rancher-token   (after bootstrap)
```

Name a task's deployment after the task (e.g. `steve-2.16-foo`), or after the
version for a released Rancher (`v2-15-3`).

Read `docs/environment.md` first: the network setup (sibling docker daemon,
shared traefik, registry) explains why the scripts reach clusters the way
they do.

## Released Rancher

```sh
scripts/deploy.sh v2-15-3 --chart-version 2.15.3 [--channel latest] [--k8s v1.34.13]
```

- `x.y.0` releases and recent patches may only be in the `latest` channel.
  Find versions with `helm search repo rancher-latest/rancher --versions`.
- `--k8s` must satisfy the chart's `kubeVersion`
  (`helm show chart rancher-latest/rancher --version <v> | grep kubeVersion`).
  The default in `scripts/lib.sh` targets the development line, so older
  releases need an older one.

## Dev build from a task

Build from the task's rancher worktree, then deploy that tag:

```sh
TAG=$(scripts/build-rancher.sh $RANCHER_WORKSPACE/<task>/rancher)
scripts/deploy.sh <task> --rancher-dir $RANCHER_WORKSPACE/<task>/rancher --tag "$TAG"
```

- `build-rancher.sh` runs `make quick-server` and `make quick-agent` and pushes
  both images to the shared registry. A cold build takes 5–10 minutes, so run
  it in the background and get notified when it's done.
- Each build gets a fresh tag (`<task>-<sha8>[-<time>]-head`). Never reuse a
  tag for a different build: the node keeps the old image cached
  (`IfNotPresent`), so a reused tag silently runs the old code.
- To change the image of a running deployment, run `deploy.sh` again with the
  new tag. It runs `helm upgrade` and keeps the cluster.
- Before a long build, check the change compiles:
  `go build ./pkg/<touched>/...`.

### Dependencies from the task (steve, wrangler, norman, apiserver, lasso, …)

To build rancher against a dependency's worktree in the same task:

```sh
cd $RANCHER_WORKSPACE/<task>/rancher
go mod edit -replace=github.com/rancher/steve=../steve
go mod tidy
```

then build as above. Only `make quick*` (what `build-rancher.sh` uses) honours
these local replaces. Check the build log for
`[context steve-context] load from client`: if it's missing, the replace wasn't
used. Don't commit the `replace`; it's for the deployment only.

### Custom webhook image

```sh
WEBHOOK=$(scripts/build-webhook.sh $RANCHER_WORKSPACE/<task>/webhook)
scripts/deploy.sh <task> ... --webhook-image "$WEBHOOK"
```

This sets the webhook image through the Rancher chart's `webhook` value. That
value becomes the `rancher-webhook` key of the `cattle-system/rancher-config`
ConfigMap, which overrides all other values Rancher passes to the webhook
system chart. Rancher still picks the chart *version* from
`rancher-webhook-version`. Only the image changes, so the chart must be
compatible with the image.

## Bootstrap

```sh
scripts/bootstrap.sh <name> [--password <new admin password>]
```

This logs in with the bootstrap password (`adminadminadmin`), optionally sets
a new admin password (at least 12 characters), sets `server-url`, marks first
login as done, and writes an admin API token to `~/.kube/k3d-<name>.rancher-token`.
If Rancher is already bootstrapped, pass the current admin password as
`--bootstrap-password`. Read the token from the file in each command that
needs it; never echo it.

## Downstream clusters

```sh
scripts/downstream.sh <name> <downstream-name> [--k8s vX.Y.Z]
```

This needs a bootstrapped Rancher. It creates a k3d cluster, imports it into
Rancher, and waits until the cluster is `active` and Rancher can list its
nodes. The downstream cluster reaches Rancher over Rancher's own docker
network: the Rancher hostname resolves to Rancher's load balancer through a
CoreDNS override. It sets `agent-tls-mode=system-store` first, because the
agent can't verify Rancher's self-signed ingress certificate in strict mode.
Its kubeconfig is `~/.kube/k3d-<downstream-name>.yaml`.

The mgmt cluster's `Ready` condition can lag behind the agent's tunnel. The
real test is a request through Rancher's proxy:
`/k8s/clusters/<id>/api/v1/nodes`. The script checks both.

## Verify

```sh
scripts/verify.sh <name> [expected-rancher-tag]
```

Prints the rancher image and `rancher --version`, the system charts and their
versions, the rancher-webhook image, and `/healthz` through the load balancer.
Don't report a deployment as working on `helm --wait` alone. Run `verify.sh`
and include its output: the image tag must be the one you built, and
`/healthz` must return 200.

## Reaching Rancher

- **From a browser:** `https://<name>.cattle.tomlebreux.com`, through the
  shared traefik.
- **From scripts here:** source `scripts/lib.sh` and use
  `rancher_curl <name> <args>` with `$(rancher_api <name>)` as the base URL. It
  goes straight to the cluster's load balancer, so it works whether or not the
  public certificate is valid.
- **kubectl:** `KUBECONFIG=~/.kube/k3d-<name>.yaml kubectl ...`.

## Clean up

```sh
scripts/cleanup.sh <name>
```

Deletes the cluster, its downstream clusters, its network and its kubeconfig
files. The shared registry and its images stay. Clean up when the task is
done, or before deploying something unrelated. Free the registry and the
host with the `docker-host-cleanup` skill, which uses
`scripts/prune-images.sh` for the registry.

## Troubleshooting

- **Pods `Pending` with `untolerated taint {node.kubernetes.io/disk-pressure}`,
  or builds fail with "needs NNKB more space":** the docker host's disk is
  full. Use the `docker-host-cleanup` skill.
- **`kubectl` gets connection refused right after creating a cluster:** the
  kubeconfig isn't the per-cluster one written by the scripts. Use
  `~/.kube/k3d-<name>.yaml`.
- **`helm --wait` times out:** look at what's actually wrong
  (`kubectl get pods -A`, `kubectl describe pod`) before retrying. Re-run the
  same script after a fix. Don't delete the cluster unless it's broken.
- **System chart missing ("specified version … doesn't exist in the index"):**
  the bundled charts in the assets image don't have the pinned version, and
  Rancher hasn't fetched the charts repo yet. See "Bundled charts, assets
  image" in `docs/glossary.md`.
- **remotedialer-proxy is never installed:** the Rancher chart sets
  `IMPERATIVE_API_DIRECT=true`, which disables it. To test it, remove that env
  var from the deployment.
- **UI extensions refuse to load on a dev build:** the dashboard compares the
  build's version (`/rancherversion`) with each extension's
  `catalog.cattle.io/rancher-version`, and `-head` tags don't compare. Build
  with a semver tag for that case: `build-rancher.sh <dir> v2.17.99-<task>`.
- **A Rancher setting reverts right after you change it:** settings whose
  `source` is `env` come from a `CATTLE_<NAME>` env var on the rancher
  deployment. Change the env var
  (`kubectl -n cattle-system set env deploy/rancher CATTLE_...=...`).
- **A downstream cluster stays in `removing` after a failed import:** clear
  its finalizers on the local cluster:
  `kubectl patch cluster.management.cattle.io <id> --type=merge -p '{"metadata":{"finalizers":[]}}'`.
