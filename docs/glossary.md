# Glossary

Shared vocabulary for Rancher work. Each entry defines the term precisely
enough to tell it apart from similar terms, and says where it lives.

Links are pinned to commits so they don't drift. They were checked against:

```
rancher/rancher               669d48fb72 (main, v2.17)
rancher/webhook               70abec7c35 (main, v0.13)
rancher/steve                 a33805cadc (main, v0.11)
rancher/frameworks-automation 40ebf69a19 (main)
```


## Branches and versions

### Release line

A Rancher minor version (`v2.16`) and every branch, in every repo, that ships
in it. A release line is always named by the Rancher minor, never by a
component's own version: steve `v0.10` is a branch in release line `v2.16`.
Almost every task targets exactly one release line.

- rancher/rancher: `release/v2.X` is the branch for minor `v2.X`; `main` is
  the development line.
- Frameworks components have their own version numbers, mapped to release
  lines in their `VERSION.md`.
- Repos like wrangler and lasso don't follow release lines.
- `new-task -line v2.16` resolves the branch of every repo for a line.

### Development line

The next, unreleased Rancher minor: `main` in rancher/rancher (currently v2.17)
and `main` in every frameworks component. Its version number is whatever
upstream `main`'s VERSION.md says, which changes each time Rancher branches.

### VERSION.md mapping

The table in a frameworks component's `VERSION.md`, on upstream `main`, that
maps its branches to Rancher minors. Only the copy on upstream `main` is
authoritative; copies on release branches and forks aren't kept up to date.
For example, webhook's ([VERSION.md](https://github.com/rancher/webhook/blob/70abec7c355bdc839499c759fd039e186b2b6548/VERSION.md)):

```
| Webhook Branch | Webhook Minor version | Rancher Minor Version | Chart Major Version |
| main           | v0.13                 | v2.17                 | 112                 |
| release/v0.12  | v0.12                 | v2.16                 | 111                 |
```

Steve calls the column `Matching Rancher Version`; webhook and
remotedialer-proxy call it `Rancher Minor Version`.

### Supported branches

The release lines that still get fixes: `baseBranchPatterns` in
rancher/rancher's [`.github/renovate.json`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/.github/renovate.json) on
`main` (currently `main`, `release/v2.16` … `release/v2.12`). "Backport to all
supported branches" means every entry except `main`, mapped to each repo's
branch through VERSION.md.

### RC, unRC

- **RC**: a `-rc.N` pre-release tag (`v0.12.1-rc.22`). Development and
  cascades mostly move RCs.
- **unRC**: replacing RC pins with the GA tag once it's out (`v1.16.0-rc.7` →
  `v1.16.0`). Done per supported branch, e.g. aks/eks/gke operator pins in
  webhook. frameworks-automation has dedicated `unrc-*` workflows and
  `*-unrc.yaml` configs.

### Frameworks components

The repos branched together with Rancher, one branch per Rancher minor:
norman, apiserver, steve, webhook, remotedialer-proxy. Only these. Other
Rancher dependencies (wrangler, lasso, dynamiclistener, remotedialer) are
versioned independently and have no per-minor branches.
Branching them when Rancher cuts a new minor is "release branching" (new
`release/v0.Y`, VERSION.md, renovate.json, CI pins, minor-bump tags).

### Chart major

The major version of a component's Helm chart, one per Rancher minor:
Rancher minor + 95 (`2.16` → `111`, `2.17` → `112`). Chart versions look like
`111.0.1+up0.12.1`: chart major, chart minor/patch, then `up` and the app
version. webhook and remotedialer-proxy record it in the `Chart Major Version`
column of VERSION.md, and the release scripts read it from there.

### build.yaml

[`build.yaml`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/build.yaml) in rancher/rancher pins component and chart
versions (`webhookVersion`, `remoteDialerProxyVersion`, `fleetVersion`,
`defaultAssetsImage`, …). `go generate` turns it into Go constants and
settings such as `rancher-webhook-version` ([`pkg/settings/setting.go`
L296-L297](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/settings/setting.go#L296-L297)). The rancher-side bump
PRs of a cascade edit this file.

## Release machinery

### frameworks-automation

[rancher/frameworks-automation](https://github.com/rancher/frameworks-automation/tree/40ebf69a196b74bb4f1020fd4104503e34e3b2d9): a Go reconciler run from GitHub Actions.
It opens dependency-bump PRs across Rancher repos and drives cascades. Humans
(or a guarded merge script) merge the PRs.

- Trigger `tag-emitted`: a `repository_dispatch` from a component's release
  workflow when it tags.
- Trigger `reconciler`: a cron every 15 minutes, and the safety net.
- Manual: `workflow_dispatch` workflows, `cascade-*` and `unrc-*`.

### Dependencies config

A YAML file under [`dependencies/`](https://github.com/rancher/frameworks-automation/tree/40ebf69a196b74bb4f1020fd4104503e34e3b2d9/dependencies) describing one
dependency graph (DAG): which repos, which branches (a `version-md` table for
the leaf), and which bump strategy per edge. Each config gets its own tracker
label (`config:<name>`). `rancher.yaml` is the canonical full graph; the
others are focused sub-graphs (e.g. `rancher-chart-webhook.yaml`: webhook →
charts → rancher).

Charts v2 splits configs per release regime: `*-legacy.yaml` for lines still
on charts v1, and new configs for v2.16+. Removing a regime means deleting
its files.

### Cascade

Landing one component release all the way into rancher/rancher, stage by
stage. For webhook on a charts v1 line: tag webhook → bump the chart in
rancher/charts `dev-v2.X` → bump `build.yaml` in rancher/rancher. On charts v2
lines there's no charts PR: the release workflow stages the chart, then
rancher is bumped.

Started with a `cascade-*.yaml` or `unrc-*.yaml` workflow and a
`rancher_branch` input.

### Tracker

The frameworks-automation issue that owns a cascade's (or bump's) state: its
stages, linked PRs, and a metadata block in the body. Labelled with its config
(`config:rancher-chart-webhook`) and leaf (`leaf:rancher:main`).

- There's one open tracker per config and branch. Dispatching again returns
  the existing one, so check for it first.
- Dispatching a cascade only creates the tracker. Stage 1, cutting the
  component RC, is done separately (the `cut-release` workflow of the
  component).

### Charts v1, charts v2

- **Charts v1** (Rancher ≤ 2.15): charts are committed to rancher/charts
  branches `dev-v2.X` (development) and `release-v2.X`, one per minor.
- **Charts v2** (Rancher 2.16+): a component's release workflow pushes its
  chart as an OCI artifact to `stgregistry.suse.com/rancher/catalog/<chart>:<version>`.
  It does this with [cargueiro](https://github.com/nicholasSUSE/cargueiro) via
  rancher/charts' `ship-staged` action. Then it dispatches rancher/charts'
  `chart-staged.yaml`, which adds the entry to `index.yaml` on the single
  `staging` branch shared by all minors.

Because one index serves every line, charts v2 entries need both bounds on
`catalog.cattle.io/rancher-version` (`">= 2.17.0-0 < 2.18.0-0"`) and
`catalog.cattle.io/kube-version`. `dev-v2.17` will never exist.

### Staged chart

A chart pushed to the staging registry and indexed on rancher/charts
`staging`, but not yet promoted. A rancher bump can't open until its chart
is staged.

### HIP-15 (`helm.sh/images`)

Helm Improvement Proposal 15: a `helm.sh/images` annotation in `Chart.yaml`
listing every image the chart deploys. cargueiro's `stamp` fills it in from
`values.yaml`, and the check fails on images tagged `latest`. webhook's source
chart still carries a `rancher/rancher-webhook:latest` entry for the charts v1
path, which the release script rewrites
([Chart.yaml](https://github.com/rancher/webhook/blob/70abec7c355bdc839499c759fd039e186b2b6548/charts/rancher-webhook/Chart.yaml)).

## Inside Rancher

### Local cluster, downstream cluster

- **Local cluster**: the cluster Rancher itself runs in (`local` in the
  management API).
- **Downstream cluster**: a cluster Rancher manages, whether provisioned or
  imported. Rancher talks to it through `cattle-cluster-agent`, which runs
  in the downstream cluster and dials back to Rancher over a tunnel
  (remotedialer).

### Controller

A reconcile loop: a handler registered on a resource type that runs whenever
an object of that type changes. In Rancher:

- **Kinds**: either wrangler-generated (`<type>Controller.OnChange(ctx, "<name>", handler)`,
  `OnRemove` for finalizer-style cleanup) or the older norman style
  (`client.AddHandler(ctx, "<name>", handler)`).
- **Naming**: the handler name string is the controller's name in logs and
  metrics. It's kebab-case: usually the resource plus its purpose
  (`cluster-stats`, `cluster-registration-token`, `hosted-operator-redeploy`).
  The Go package is the name without dashes (`clusterstats`).
- **Location**: `pkg/controllers/<context>/<name>/`, registered from that
  context's `Register` function. Example: the cluster-stats controller is
  [`pkg/controllers/management/clusterstats`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/controllers/management/clusterstats/statsaggregator.go#L53-L67),
  registered in [`management/controller.go` L42](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/controllers/management/controller.go#L42).
- **Patterns**: see `docs/wrangler.md`.

### Controller context

Which process a controller runs in, against which cluster, and how many
copies of it run. It's determined by the `pkg/controllers/` subdirectory, and
a controller must be placed by what it watches: a management-type controller
in a per-cluster context runs once per downstream cluster, and a per-cluster
controller in the management context never sees downstream objects.

```
directory                      runs                                   context type
management/                    once, in the leader, on the local      config.ManagementContext
                               cluster's management.cattle.io types
managementuser/                once per downstream cluster, in        config.UserContext
                               Rancher, watching that cluster
managementagent/               inside the downstream cluster          config.UserOnlyContext
                               (cattle-cluster-agent)
dashboard/                     the local cluster; system charts,      wrangler.Context
                               catalog, newer wrangler controllers
provisioningv2/, capr/         provisioning v2 / RKE2-K3s (CAPI-based)
*legacy, *api                  older or API-server-side variants
```

### Extension API server, ext store

Rancher embeds a Kubernetes extension API server (via steve) that serves the
`ext.cattle.io` group. An **ext store** is a `rest.Storage` implementation
behind one resource of that group. Unlike a CRD, there's no stored object and
no controller: the store computes each response itself (from memory, other
resources, or its own backing storage), and supports only the verbs it
implements (e.g. get and list only). It fits imperative or computed resources
(requests, per-user views, aggregated data); declarative state that
controllers reconcile belongs in a CRD.

- Server: [`pkg/ext/extension_apiserver.go`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/ext/extension_apiserver.go)
- Stores: `pkg/ext/stores/<name>/`, installed in
  [`pkg/ext/stores/install.go`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/ext/stores/install.go) via
  `server.Install(GVK, store)`. Examples: `useractivity`, `selfuser`,
  `tokens`, `kubeconfig`.
- Types: [`pkg/apis/ext.cattle.io/v1`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/apis/ext.cattle.io/v1/types.go),
  followed by codegen.

### System chart

A chart Rancher installs and upgrades itself in the local cluster, at a version
pinned by Rancher: rancher-webhook, fleet, remotedialer-proxy, turtles,
operators. Users don't pick or install these; charts users install from Apps
are app charts.

- Installed by controllers in `pkg/controllers/dashboard/{systemcharts,webhookchart,fleetcharts}`
  through `system.Manager.Ensure` ([`pkg/catalogv2/system/system.go`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/catalogv2/system/system.go#L348)).
- The version comes from build.yaml-backed settings (exact or minimum).
- The installer reads the index with filtering off
  ([system.go L393](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/catalogv2/system/system.go#L393)), so
  `rancher-version` and `kube-version` annotations are not enforced for system
  charts.

### Bundled charts, assets image

Rancher starts with a copy of the charts repo so it works before (or without)
fetching the real one. The copy comes from the **assets image**
(`rancher/rancher-assets:<line>-<timestamp>-dev`, `defaultAssetsImage` in
build.yaml and `assetsImage.tag` in the chart's `values.yaml`). The
`rancher-charts-copy` init container unpacks it
([deployment.yaml L77-L83](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/chart/templates/deployment.yaml#L77-L83)).

Until Rancher fetches the upstream charts repo, the bundle is the whole index,
so the assets image must contain every chart version build.yaml pins. If a
fetch fails, Rancher silently keeps using the bundle.

### steve

[rancher/steve](https://github.com/rancher/steve/tree/a33805cadc93b5dd2cd3d299c8d7909e9bf68bfe): Rancher's Kubernetes API proxy, serving `/v1`.
Rancher's UI uses it for every resource list and watch.

- It adds schemas, RBAC-aware access, filtering, sorting and pagination.
- With the SQL cache (`pkg/sqlcache`, "vai"), list queries run against a
  SQLite-backed informer cache.
- It's a frameworks component: one minor per Rancher minor.

### wrangler, lasso

- **lasso**: the low-level controller runtime (shared informers, work queues,
  handler retries and backoff).
- **wrangler**: built on lasso. It provides code generation (typed clients,
  controllers and caches under `pkg/generated/controllers/<group>/`), the
  `OnChange` / `apply` / relatedresource helpers, and the shared
  `wrangler.Context`.
- Rancher pins both in `go.mod` (lasso v0.2.x, wrangler/v3). Neither follows
  release lines. See `docs/wrangler.md` for patterns.

### Meta proxy

Rancher's outbound HTTP relay at `/meta/proxy/<host>/<path>`
([`pkg/httpproxy`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/httpproxy/proxy.go), mounted in
[`pkg/multiclustermanager/routes.go` L194](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/multiclustermanager/routes.go#L194)).
The UI and extensions use it to call third-party APIs without CORS. It
optionally injects cloud-credential secrets server-side through
`X-API-CattleAuth-Header` signers (awsv4, bearer, basic, digest, arbitrary).

Allowed destinations come from the `whitelist-domain` setting plus
`ProxyEndpoint` objects (`management.cattle.io/v3`,
[`proxy_types.go`](https://github.com/rancher/rancher/blob/669d48fb728a54856592ff689c277a4f7a26f12e/pkg/apis/management.cattle.io/v3/proxy_types.go)).

## Ways of working

### Upstream, fork

- **Upstream**: the canonical `rancher/<repo>`. PRs target its branches.
- **Fork**: Tom's copy on GitHub, where branches are pushed. Mostly
  `tomleb/rancher-<repo>` (`tomleb/rancher-steve`, `tomleb/rancher-webhook`),
  except rancher/rancher itself, whose fork is `tomleb/rancher`.
- In task worktrees, `origin` is the fork and `upstream` is upstream.

### Task

One unit of work created by `new-task`: one directory, one branch name shared
by every repo in it, one release line. See the `rancher-new-task` skill.

### Backport, forward-port

- **Backport**: porting a change merged on `main` (or a newer line) to older
  supported release branches.
- **Forward-port**: the reverse.
- Each target branch gets its own PR, on the component's branch for that
  line, and the body starts with `# Issue <rancher/rancher issue URL>`.

### QA template

A comment on the rancher/rancher issue telling QA how to verify a fix. It
starts with `# QA Template` and covers the root cause in plain language,
copy-pasteable test steps, and a `## Regression` section. It's written for a
QA engineer who hasn't read the code, in Tom's voice. Backport issues get the
same or an adapted template.
