#!/bin/bash
# ==============================================================================
# destroy.sh - tear the lab down, then ask Google what is left. Safe to rerun.
#
# The database and its backups go for good: there is no final backup.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

if [ ! -f credentials.json ]; then
  echo "ERROR: credentials.json is missing: put a service account key here." >&2
  exit 1
fi
gcloud auth activate-service-account --key-file=credentials.json \
  >/dev/null 2>&1

# ==============================================================================
# TERRAFORM DESTROY
# ==============================================================================

state=01-sqlserver/terraform.tfstate
if [ -f "${state}" ] && [ "$(jq '.resources | length' "${state}")" != "0" ]
then
  echo "NOTE: Destroying the SQL Server lab."
  terraform -chdir=01-sqlserver init -input=false >/dev/null
  terraform -chdir=01-sqlserver destroy -auto-approve -input=false
else
  echo "NOTE: The Terraform state is empty; skipping."
fi

# ==============================================================================
# LEFTOVER CHECK
# ==============================================================================

echo "NOTE: Checking for leftovers."
found=$(./leftovers.sh)
if [ -n "${found}" ]; then
  echo "ERROR: Leftovers found:" >&2
  echo "${found}" >&2
  exit 1
fi
echo "NOTE: Nothing left in Google Cloud. Teardown complete."
