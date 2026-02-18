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
INBOX_DIR="${CAPSULE_DIR}/ingest/inbox"
DONE_DIR="${CAPSULE_DIR}/ingest/processed"
LOG_DIR="${CAPSULE_DIR}/logs"
ALLOWED_SOURCES="${INGEST_ALLOWED_SOURCES:-${SNS_SOURCES:-}}"
TS="$(date -u +%Y%m%dT%H%M%SZ)"

mkdir -p "${INBOX_DIR}" "${DONE_DIR}" "${LOG_DIR}"

if [ ! -f "${DB_PATH}" ]; then
  echo "[ingest] ${TS} db missing, skip" >> "${LOG_DIR}/ingest.log"
else
  if ! command -v python3 >/dev/null 2>&1; then
    echo "[ingest] ${TS} python3 not found, skip" >> "${LOG_DIR}/ingest.log"
  else
    for f in "${INBOX_DIR}"/*.jsonl "${INBOX_DIR}"/*.json; do
      if [ -f "$f" ]; then
        echo "[ingest] ${TS} processing $f" >> "${LOG_DIR}/ingest.log"
        if [ -n "${ALLOWED_SOURCES}" ]; then
          python3 "$(dirname "$0")/tool_ingest_file.py" "${DB_PATH}" "$f" --allowed-sources "${ALLOWED_SOURCES}" >> "${LOG_DIR}/ingest.log" 2>&1
        else
          python3 "$(dirname "$0")/tool_ingest_file.py" "${DB_PATH}" "$f" >> "${LOG_DIR}/ingest.log" 2>&1
        fi
        base="$(basename "$f")"
        mv "$f" "${DONE_DIR}/${TS}__${base}" 2>> "${LOG_DIR}/ingest.log"
      fi
    done
  fi
fi
