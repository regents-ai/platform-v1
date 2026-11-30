#!/usr/bin/env bash
set -euo pipefail

# Runs real-commit PostgreSQL concurrency proofs against a fresh throwaway local
# database (never inside Ecto Sandbox, which serializes queries on one connection
# and masks READ COMMITTED races).

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DB_NAME="regents_cc_$$_dev"

cleanup() {
  (
    cd "$ROOT_DIR/platform"
    REGENTS_DEV_DATABASE="$DB_NAME" \
      mix ecto.drop --force-drop --quiet >/dev/null 2>&1 || true
  )
}

trap cleanup EXIT

cd "$ROOT_DIR/platform"

echo "== Setting up throwaway database (${DB_NAME}) =="
REGENTS_DEV_DATABASE="$DB_NAME" mix ecto.create --quiet
REGENTS_DEV_DATABASE="$DB_NAME" mix regents.setup_local_auth

echo "== Running real-commit PostgreSQL concurrency checks =="
REGENTS_DEV_DATABASE="$DB_NAME" mix run scripts/check_concurrency.exs
