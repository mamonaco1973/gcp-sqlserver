#!/bin/bash
# ==============================================================================
# api_setup.sh - turn on the Google APIs this lab uses. Safe to rerun.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
project_id=$(jq -r .project_id credentials.json)

echo "NOTE: Enabling the APIs needed for the build."

# One call: Google enables them together, far quicker than one at a time.
# iap carries the SSH sessions validate.sh runs its database checks over.
gcloud services enable --project "${project_id}" \
  cloudresourcemanager.googleapis.com \
  compute.googleapis.com \
  dns.googleapis.com \
  iap.googleapis.com \
  secretmanager.googleapis.com \
  servicenetworking.googleapis.com \
  sqladmin.googleapis.com
