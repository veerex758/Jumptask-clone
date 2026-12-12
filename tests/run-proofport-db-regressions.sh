#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${PROOFPORT_DATABASE_URL:-}" ]]; then
  echo "PROOFPORT_DATABASE_URL is required for the ProofPort SQL regression suite." >&2
  echo "Set it to the direct database connection URL for the designated ProofPort Supabase project." >&2
  exit 2
fi

if ! command -v psql >/dev/null 2>&1; then
  echo "psql is required. Install the PostgreSQL client tools and retry." >&2
  exit 2
fi

# Do not echo the connection URL. The SQL file contains 20 ordered regression
# sections. Mutating tests have their own BEGIN/ROLLBACK; read-only checks
# inspect schema, grants, RLS, indexes and Storage policies.
psql --no-psqlrc --set ON_ERROR_STOP=1 \
  --file "$(dirname "$0")/proofport_full_regression.sql" \
  "$PROOFPORT_DATABASE_URL"
