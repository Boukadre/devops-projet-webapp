#!/usr/bin/env bash
# Detruit toute l'infrastructure (confirmation demandee par Terraform).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${ARM_SUBSCRIPTION_ID:?exporter ARM_SUBSCRIPTION_ID}"
export TF_VAR_my_ip="${TF_VAR_my_ip:-0.0.0.0}"

terraform -chdir="$ROOT/infra" destroy "$@"
rm -f "$ROOT/ansible/inventory.ini"
echo "Infrastructure detruite."
