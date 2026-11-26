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
