#!/usr/bin/env bash
set -euo pipefail

: "${PROOFPORT_DATABASE_URL:?Set PROOFPORT_DATABASE_URL to an isolated local Supabase database URL}"

restore_db="proofport_restore_smoke_${GITHUB_RUN_ID:-$$}"
work_dir="$(mktemp -d)"
backup_file="$work_dir/proofport-fixture.dump"

cleanup() {
  dropdb --if-exists --maintenance-db="$PROOFPORT_DATABASE_URL" "$restore_db" >/dev/null 2>&1 || true
  psql "$PROOFPORT_DATABASE_URL" -v ON_ERROR_STOP=1 \
    -c 'DROP SCHEMA IF EXISTS proofport_backup_fixture CASCADE' >/dev/null 2>&1 || true
  rm -rf "$work_dir"
}
trap cleanup EXIT

chmod 700 "$work_dir"

psql "$PROOFPORT_DATABASE_URL" -v ON_ERROR_STOP=1 <<'SQL'
DROP SCHEMA IF EXISTS proofport_backup_fixture CASCADE;
CREATE SCHEMA proofport_backup_fixture;

CREATE TABLE proofport_backup_fixture.workspaces (
  id uuid PRIMARY KEY,
  display_name text NOT NULL
);

CREATE TABLE proofport_backup_fixture.documents (
  id uuid PRIMARY KEY,
  workspace_id uuid NOT NULL REFERENCES proofport_backup_fixture.workspaces(id),
  storage_path text NOT NULL,
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$')
);

CREATE TABLE proofport_backup_fixture.document_scans (
  document_id uuid PRIMARY KEY REFERENCES proofport_backup_fixture.documents(id),
  scan_status text NOT NULL CHECK (scan_status IN ('clean','infected')),
  scanner text NOT NULL
);

INSERT INTO proofport_backup_fixture.workspaces
  (id, display_name)
VALUES
  ('11111111-1111-4111-8111-111111111111', 'Synthetic Restore Test');

INSERT INTO proofport_backup_fixture.documents
  (id, workspace_id, storage_path, sha256)
VALUES
  ('22222222-2222-4222-8222-222222222222',
   '11111111-1111-4111-8111-111111111111',
   '11111111-1111-4111-8111-111111111111/_test/synthetic-document.pdf',
   'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');

INSERT INTO proofport_backup_fixture.document_scans
  (document_id, scan_status, scanner)
VALUES
  ('22222222-2222-4222-8222-222222222222', 'clean', 'ClamAV');
SQL

pg_dump --format=custom --schema=proofport_backup_fixture \
  --file="$backup_file" "$PROOFPORT_DATABASE_URL"
test -s "$backup_file"
sha256sum "$backup_file"

psql "$PROOFPORT_DATABASE_URL" -v ON_ERROR_STOP=1 \
  -c 'DROP SCHEMA proofport_backup_fixture CASCADE'

createdb --maintenance-db="$PROOFPORT_DATABASE_URL" "$restore_db"

restore_url="$(python3 - "$PROOFPORT_DATABASE_URL" "$restore_db" <<'PY'
import sys
from urllib.parse import urlsplit, urlunsplit

source = urlsplit(sys.argv[1])
print(urlunsplit((source.scheme, source.netloc, "/" + sys.argv[2], source.query, source.fragment)))
PY
)"

pg_restore --exit-on-error --no-owner --no-privileges \
  --dbname="$restore_url" "$backup_file"

actual="$(psql "$restore_url" -v ON_ERROR_STOP=1 -At -F '|' -c "
  SELECT
    (SELECT count(*) FROM proofport_backup_fixture.workspaces),
    (SELECT count(*) FROM proofport_backup_fixture.documents),
    (SELECT count(*) FROM proofport_backup_fixture.document_scans),
    (SELECT bool_and(sha256 = repeat('a', 64))
       FROM proofport_backup_fixture.documents);
")"
expected="1|1|1|t"

if [[ "$actual" != "$expected" ]]; then
  echo "Backup/restore smoke test mismatch: expected $expected, received $actual" >&2
  exit 1
fi

echo "PASS: logical dump restored synthetic workspace, document metadata and scan ledger into a separate database."
