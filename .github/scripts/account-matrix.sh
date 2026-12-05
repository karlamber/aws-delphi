#!/usr/bin/env bash
# Print a GitHub Actions matrix, as compact JSON, for the selected accounts.
# Usage: account-matrix.sh <dev run|skip> <prod run|skip> <plan|apply>
# plan selects the dev-plan and prod-plan environments; apply selects dev and
# prod. A job-level if: cannot read the matrix context, so workflows build the
# matrix here and skip the job when the include list is empty.
set -euo pipefail

dev="${1:?dev is run or skip}"
prod="${2:?prod is run or skip}"
role="${3:?role is plan or apply}"

case "$role" in
  plan) suffix="-plan" ;;
  apply) suffix="" ;;
  *) echo "role must be plan or apply" >&2; exit 1 ;;
esac

jq -cn --arg dev "$dev" --arg prod "$prod" --arg suffix "$suffix" '{include: [
  (if $dev == "run" then {env: "dev", account_dir: "aws-delphi-dev", github_environment: ("dev" + $suffix)} else empty end),
  (if $prod == "run" then {env: "prod", account_dir: "aws-delphi-prod", github_environment: ("prod" + $suffix)} else empty end)
]}'
