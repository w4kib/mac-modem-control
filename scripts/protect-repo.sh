#!/usr/bin/env bash
# protect-repo.sh [owner/repo]: apply the repository protections this project relies on, through the GitHub API.
#   - main: changes only through a pull request whose `Swift` check passes; no force-push, no deletion.
#   - v* tags: only a repository admin can create, move or delete them.
#   - `release` environment: the signing secrets are released only to v* tag runs (and, where the plan allows
#     required reviewers, after the owner approves).
#   - Actions: every third-party action pinned to a commit SHA, read-only default token, approval for outside PRs
#     (public repositories only).
# Needs a public repository or a paid plan (the API answers 403 on a private repository on the free plan), and
# admin rights. Safe to run again. DRY_RUN=1 prints what it would send. REVIEWER=<login> picks who approves releases.
set -euo pipefail
repo="${1:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
reviewer="${REVIEWER:-$(gh api user -q .login)}"
reviewer_id="$(gh api "users/$reviewer" -q .id)"

call() { # METHOD PATH [JSON]
  if [ -n "${DRY_RUN:-}" ]; then echo "$1 $2 ${3:-}"; return 0; fi
  if [ -n "${3:-}" ]; then gh api -X "$1" "repos/$repo/$2" --input - <<<"$3" >/dev/null; else gh api -X "$1" "repos/$repo/$2" >/dev/null; fi
}

ruleset() { # NAME JSON
  local id=""
  [ -n "${DRY_RUN:-}" ] || id="$(gh api "repos/$repo/rulesets" -q ".[] | select(.name==\"$1\") | .id")"
  if [ -n "$id" ]; then call PUT "rulesets/$id" "$2"; else call POST rulesets "$2"; fi
  echo "ruleset '$1' applied"
}

ruleset "main" '{
  "name": "main", "target": "branch", "enforcement": "active",
  "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
  "bypass_actors": [],
  "rules": [
    {"type": "deletion"},
    {"type": "non_fast_forward"},
    {"type": "pull_request", "parameters": {
      "required_approving_review_count": 0, "dismiss_stale_reviews_on_push": true,
      "require_code_owner_review": false, "require_last_push_approval": false,
      "required_review_thread_resolution": false}},
    {"type": "required_status_checks", "parameters": {
      "strict_required_status_checks_policy": true,
      "required_status_checks": [{"context": "Swift"}]}}
  ]}'

# Role 5 is "Admin": the only actor allowed to create a release tag.
ruleset "release tags" '{
  "name": "release tags", "target": "tag", "enforcement": "active",
  "conditions": {"ref_name": {"include": ["refs/tags/v*"], "exclude": []}},
  "bypass_actors": [{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}],
  "rules": [{"type": "creation"}, {"type": "update"}, {"type": "deletion"}, {"type": "non_fast_forward"}]}'

env_body='"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}'
# Required reviewers on a private repository need GitHub Enterprise. Without them the tag ruleset above is the
# gate: only an admin can create a v* tag, and the environment only accepts v* tags.
if call PUT environments/release "{\"reviewers\": [{\"type\": \"User\", \"id\": $reviewer_id}], \"prevent_self_review\": false, $env_body}" 2>/dev/null; then
  approval="approver: $reviewer"
else
  call PUT environments/release "{$env_body}"
  approval="no approval step: this plan has no required reviewers on a private repository"
fi
policies=""
[ -n "${DRY_RUN:-}" ] || policies="$(gh api "repos/$repo/environments/release/deployment-branch-policies" -q '.branch_policies[].name' 2>/dev/null || true)"
if grep -qx 'v\*' <<<"$policies"; then
  echo "environment 'release': tag policy v* already set"
else
  call POST environments/release/deployment-branch-policies '{"name": "v*", "type": "tag"}'
fi
echo "environment 'release' applied ($approval)"

call PUT actions/permissions '{"enabled": true, "allowed_actions": "all", "sha_pinning_required": true}'
call PUT actions/permissions/workflow '{"default_workflow_permissions": "read", "can_approve_pull_request_reviews": false}'
# Only exists for public repositories (a private one has no outside forks).
call PUT actions/permissions/fork-pr-contributor-approval '{"approval_policy": "all_external_contributors"}' 2>/dev/null \
  || echo "fork PR approval: not available on a private repository (rerun after making it public)"
echo "actions settings applied"

echo
echo "Still by hand: put the five signing secrets in the 'release' environment (Settings > Environments > release),"
echo "then delete them from the repository secrets, which any workflow on any branch can read."
echo "Collaborators with write access (they could push branches):"
gh api "repos/$repo/collaborators" -q '.[] | "  \(.login)  \(.role_name)"'
