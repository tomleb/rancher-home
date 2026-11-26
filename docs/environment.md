# Environment

Facts about the machine and accounts the agent runs with. Skills refer here
instead of hard-coding them, so they also work on another machine once this
file is adapted.

## GitHub credentials

- The token for rancher org writes is in `/opt/data/.gh_pr_token`: creating
  PRs, pushing to forks, issues, `workflow_dispatch`, private repos. Use it
  per command so it never shows up in output:
  `GH_TOKEN=$(cat /opt/data/.gh_pr_token) gh ...`.
- git authenticates through gh's credential helper, which also honours
  `GH_TOKEN`. To push with the token without putting it in the URL:
  ```sh
  GH_TOKEN=$(cat /opt/data/.gh_pr_token) git push origin HEAD
  ```
- `gh pr edit` and other GraphQL-only commands need scopes the token doesn't
  have. Use the REST API (`gh api -X PATCH ...`) instead.
- Never write a token into a file in a repo, a commit, or a PR.

## Docker and networking

- The agent talks to a **sibling docker daemon** through its socket. It's not
  in the same network namespace as the containers it starts. `localhost`
  and `0.0.0.0` are this container, not the docker host. Reach ports the
  docker host publishes through the bridge gateway (normally `172.17.0.1`):
  `docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}'`.
- The daemon doing pulls and pushes can't resolve container names. Push to
  the k3d registry as `127.0.0.1:5005/...`. Inside clusters, the same images
  are `k3d-rancher-registry:5005/...`.
- A shared **traefik** reverse proxy routes `*.cattle.tomlebreux.com` (Rancher
  instances) and `*.apps.tomlebreux.com` (other apps) over HTTPS. It joins any
  docker network labelled `docker-network-autoconnect.target=proxy`
  automatically, and routes containers by their `traefik.*` labels.
- Tom's own containers also run on this daemon (e.g.
  `k3d-rancher-smoke-registry` on port 5055). Pick free ports and names for
  anything new, and check it really started.
- The docker host's disk is usually close to full. Tom pre-approves
  `docker system prune -af` when it is. Never prune volumes: his data lives in
  them.

## Tools

`docker`, `k3d`, `helm`, `kubectl`, `terraform`, `jq` and `go` are installed.
Anything else (e.g. `shellcheck`) has to be downloaded to `/tmp` for a single
use. Permanent additions go through a PR to Tom's worklab repo.
