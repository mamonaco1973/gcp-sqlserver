#!/bin/bash
# ==============================================================================
# apply.sh - build the Cloud SQL for SQL Server lab, then validate it. Safe
# to rerun.
#
# Order: check_env.sh, Terraform (VPC, Cloud SQL, then the Adminer VM whose
# first boot loads Pagila), validate.sh.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

# ==============================================================================
# STEP 0: ENVIRONMENT
# ==============================================================================

./check_env.sh

# ==============================================================================
# STEP 1: TERRAFORM
# ==============================================================================

echo "NOTE: Building the Cloud SQL instance and the Adminer VM."
terraform -chdir=01-sqlserver init -input=false
terraform -chdir=01-sqlserver apply -auto-approve -input=false

# ==============================================================================
# STEP 2: VALIDATE
# ==============================================================================

./validate.sh
