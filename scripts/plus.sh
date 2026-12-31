#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
umask 077
if [ ! -f .payflow.env ]; then
  (
    set -C
    {
      printf 'RISK_DB_PASSWORD=%s\n' "$(openssl rand -hex 24)"
      printf 'RISK_TOKEN=%s\n' "$(openssl rand -hex 24)"
      printf 'GRAFANA_PASSWORD=%s\n' "$(openssl rand -hex 24)"
    } > .payflow.env
  )
fi
if [ "${1:-}" = keys ]; then
  grep -E '^(RISK_TOKEN|GRAFANA_PASSWORD)=' .payflow.env
  exit
fi
if [ "$#" -eq 0 ]; then set -- up -d --build --wait --wait-timeout 180; fi
if [ -f .env ]; then set -- --env-file .env --env-file .payflow.env "$@"
else set -- --env-file .payflow.env "$@"; fi
exec docker compose -f compose.yaml -f compose.plus.yaml "$@"
