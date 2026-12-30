#!/bin/bash
# ==============================================================================
# leftovers.sh - list what Google Cloud still holds under this lab's names
#
# check_env.sh runs it before a build and destroy.sh after a teardown. It asks
# Google, not Terraform, so it also catches what a lost state file would hide.
# Prints nothing when nothing is left. A failed call stops the script: "could
# not look" must not read as "nothing there".
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
CLOUDSDK_CORE_PROJECT=$(jq -r .project_id credentials.json)
export CLOUDSDK_CORE_PROJECT

# look LABEL FILTER GCLOUD-ARGS...: print any match under LABEL. Exact names,
# so another lab's resources are never reported.
look() {
  local label=$1 filter=$2 items
  shift 2
  items=$(gcloud "$@" list --filter="${filter}" --format='value(name)' \
    --verbosity=error)
  [ -z "${items}" ] || echo "  ${label}: $(tr '\n' ' ' <<<"${items}")"
}

look "Cloud SQL instance" 'name=sqlserver-instance' sql instances
look "VM" 'name=adminer-vm' compute instances
look "Disk" 'name=adminer-vm' compute disks
look "Secret" 'name~/sqlserver-credentials$' secrets
look "DNS zone" 'name=internal-sqlserver-zone' dns managed-zones
look "Firewall rule" 'name:(sqlserver-allow-http sqlserver-allow-ssh)' \
  compute firewall-rules
look "Reserved range" 'name=sqlserver-private-ip-alloc' compute addresses
look "VPC" 'name=sqlserver-vpc' compute networks
