#!/bin/sh
(
set -eu
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v users_pw="$USERS_PASSWORD" -v ledger_pw="$LEDGER_PASSWORD" <<'SQL'
CREATE ROLE pf_users LOGIN PASSWORD :'users_pw';
CREATE ROLE pf_ledger LOGIN PASSWORD :'ledger_pw';
SQL
)
