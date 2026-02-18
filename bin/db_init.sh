#!/usr/bin/env bash

if [ -f "$(dirname "$0")/lib_env.sh" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/lib_env.sh"
  bootstrap_nix_env || true
fi


# Load config if present
if [ -f "$(dirname "$0")/../config/capsule.env" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/../config/capsule.env"
fi

# Default CAPSULE_DIR
if [ -z "${CAPSULE_DIR:-}" ]; then
  CAPSULE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
fi

STATE_DIR="${CAPSULE_DIR}/state"
DB_PATH="${STATE_DIR}/capsule.sqlite"
SQL_PATH="$(dirname "$0")/../sql/schema.sql"
LOG_DIR="${CAPSULE_DIR}/logs"
TS="$(date -u +%Y%m%dT%H%M%SZ)"

mkdir -p "$STATE_DIR" "$LOG_DIR"

if ! command -v sqlite3 >/dev/null 2>&1; then
  echo "[db_init] sqlite3 not found" >> "${LOG_DIR}/db_init.log"
  echo "[db_init] ${TS} done" >> "${LOG_DIR}/db_init.log"
else
  if [ -f "$DB_PATH" ]; then
    echo "[db_init] ${TS} db exists: ${DB_PATH}" >> "${LOG_DIR}/db_init.log"
  else
    echo "[db_init] ${TS} creating db: ${DB_PATH}" >> "${LOG_DIR}/db_init.log"
    : > "$DB_PATH"
  fi

  sqlite3 "$DB_PATH" < "$SQL_PATH" >> "${LOG_DIR}/db_init.log" 2>&1
  sqlite3 "$DB_PATH" "PRAGMA integrity_check;" >> "${LOG_DIR}/db_init.log" 2>&1
  echo "[db_init] ${TS} done" >> "${LOG_DIR}/db_init.log"
fi
