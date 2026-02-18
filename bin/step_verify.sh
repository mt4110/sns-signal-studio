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

DB_PATH="${CAPSULE_DIR}/state/capsule.sqlite"
LOG_DIR="${CAPSULE_DIR}/logs"
TS="$(date -u +%Y%m%dT%H%M%SZ)"

mkdir -p "${LOG_DIR}"

if [ -f "${DB_PATH}" ]; then
  sqlite3 "${DB_PATH}" "PRAGMA integrity_check;" >> "${LOG_DIR}/verify.log" 2>&1
  sqlite3 "${DB_PATH}" "INSERT INTO health(key,value) VALUES('last_verify_utc', strftime('%Y-%m-%dT%H:%M:%SZ','now')) ON CONFLICT(key) DO UPDATE SET value=excluded.value;" >> "${LOG_DIR}/verify.log" 2>&1
  echo "[verify] ${TS} ok" >> "${LOG_DIR}/verify.log"
else
  echo "[verify] ${TS} db missing" >> "${LOG_DIR}/verify.log"
fi
