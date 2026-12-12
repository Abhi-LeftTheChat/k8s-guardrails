#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"

# A solo owner cannot approve their own PR. Set APPROVALS=0 in that case.
approvals=${APPROVALS:-1}
[[ $approvals =~ ^[0-6]$ ]] || { echo 'APPROVALS must be between 0 and 6.' >&2; exit 2; }
repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
jq -n --argjson approvals "$approvals" '{
  required_status_checks: {strict: true, contexts: ["conftest"]},
  enforce_admins: true,
  required_pull_request_reviews: {
    required_approving_review_count: $approvals,
    require_code_owner_reviews: ($approvals > 0)
  },
  restrictions: null
}' | gh api --method PUT "repos/$repo/branches/main/protection" --input -
