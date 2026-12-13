#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${PROOFPORT_DATABASE_URL:-}" ]]; then
  echo "PROOFPORT_DATABASE_URL is required for the ProofPort SQL regression suite." >&2
  echo "Use the connection URL printed by the local Supabase stack." >&2
  exit 2
fi

if ! command -v psql >/dev/null 2>&1; then
  echo "psql is required. Install the PostgreSQL client tools and retry." >&2
  exit 2
fi

# Guard against accidentally running synthetic write tests against any hosted
# database. Only loopback connections from the local Supabase/Postgres stack
# are permitted. Never print the connection URL (it contains credentials).
if ! db_host="$(node -e 'process.stdout.write(new URL(process.env.PROOFPORT_DATABASE_URL).hostname)')"; then
  echo "PROOFPORT_DATABASE_URL is not a valid PostgreSQL URL." >&2
  exit 2
fi

case "$db_host" in
  localhost|127.0.0.1|::1|\[::1\]) ;;
  *)
    echo "Refusing to run ProofPort SQL regressions against a non-local database host." >&2
    exit 2
    ;;
esac

# The SQL file contains 22 ordered regression sections. Mutating tests use
# synthetic fixtures and their own BEGIN/ROLLBACK; read-only checks inspect
# schema, grants, RLS, indexes and Storage policies.
psql --no-psqlrc --set ON_ERROR_STOP=1 \
  --file "$(dirname "$0")/proofport_full_regression.sql" \
  "$PROOFPORT_DATABASE_URL"
