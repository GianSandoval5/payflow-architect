#!/bin/sh
# Use only with a dedicated PayFlow namespace on the selected cluster.
set -eu
umask 077
cd "$(dirname "$0")/.."
if ! kubectl get namespace payflow >/dev/null 2>&1; then kubectl create namespace payflow; fi
existing=$(kubectl -n payflow get secret payflow-private --ignore-not-found -o name)
if [ -z "$existing" ]; then
  if [ -n "$(kubectl -n payflow get pvc payflow-db --ignore-not-found -o name)" ]; then
    echo "Restore the original payflow-private Secret before mounting this database." >&2
    exit 1
  fi
  secrets=$(mktemp)
  trap 'rm -f "$secrets"' EXIT
  for key in POSTGRES_PASSWORD USERS_PASSWORD LEDGER_PASSWORD RISK_DB_PASSWORD RISK_TOKEN GF_SECURITY_ADMIN_PASSWORD; do
    value=$(openssl rand -hex 24)
    printf '%s=%s\n' "$key" "$value" >>"$secrets"
  done
  kubectl -n payflow create secret generic payflow-private --from-env-file="$secrets"
fi
