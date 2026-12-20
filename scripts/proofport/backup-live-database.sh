#!/usr/bin/env bash
set -euo pipefail
set +x

: "${SUPABASE_DB_URL:?Set SUPABASE_DB_URL in your local shell. Never paste the URL into chat or commit it.}"

if ! command -v supabase >/dev/null 2>&1; then
  echo "Supabase CLI is required. Install it locally and retry." >&2
  exit 2
fi

if ! command -v sha256sum >/dev/null 2>&1; then
  echo "sha256sum is required to create the backup integrity manifest." >&2
  exit 2
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 is required to create the backup manifest." >&2
  exit 2
fi

# Never print the connection string: it contains the database password.
db_host="$(python3 - <<'PY'
import os
from urllib.parse import urlsplit

value = os.environ["SUPABASE_DB_URL"]
parsed = urlsplit(value)
if parsed.scheme not in ("postgres", "postgresql") or not parsed.hostname:
    raise SystemExit("SUPABASE_DB_URL must be a valid PostgreSQL URL.")
print(parsed.hostname)
PY
)"

root_dir="${PROOFPORT_BACKUP_ROOT:-$HOME/proofport-backups}"
umask 077
mkdir -p "$root_dir"
chmod 700 "$root_dir"

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
backup_dir="$root_dir/$timestamp"
mkdir -m 700 "$backup_dir"

cleanup_on_error() {
  if [[ "$?" -ne 0 ]]; then
    echo "Backup failed. Partial files remain in the restricted directory for inspection: $backup_dir" >&2
  fi
}
trap cleanup_on_error EXIT

supabase --version > "$backup_dir/supabase-cli-version.txt"

# Supabase's logical dump excludes managed schemas such as auth and storage.
# These three exports preserve user roles, schema definitions and table data.
supabase db dump --db-url "$SUPABASE_DB_URL" -f "$backup_dir/roles.sql" --role-only
supabase db dump --db-url "$SUPABASE_DB_URL" -f "$backup_dir/schema.sql"
supabase db dump --db-url "$SUPABASE_DB_URL" -f "$backup_dir/data.sql" \
  --data-only --use-copy -x "storage.buckets_vectors" -x "storage.vector_indexes"

(
  cd "$backup_dir"
  sha256sum roles.sql schema.sql data.sql supabase-cli-version.txt > SHA256SUMS
  wc -c roles.sql schema.sql data.sql supabase-cli-version.txt > FILE_SIZES.txt
)

cat > "$backup_dir/README.txt" <<EOF
ProofPort logical database export
Created UTC: $timestamp
Database host: $db_host

This is a logical PostgreSQL export only.
It does not include Supabase-managed auth or storage schemas, Storage object bytes,
Edge Function deployments, project settings, or secret values.
Store an encrypted copy away from this machine.
Do not upload this folder to GitHub or send it through email/chat.
EOF
chmod 600 "$backup_dir"/*

echo "PASS: ProofPort logical database exports created."
echo "Backup directory: $backup_dir"
echo "Files: roles.sql, schema.sql, data.sql, SHA256SUMS, FILE_SIZES.txt"
echo "Next: copy this folder to a second encrypted location and complete an isolated restore drill."
