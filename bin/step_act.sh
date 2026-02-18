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
RUN_DIR="${CAPSULE_DIR}/run"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
MAX_PER_TICK="5"

mkdir -p "${LOG_DIR}" "${RUN_DIR}"

if [ ! -f "${DB_PATH}" ]; then
  echo "[act] ${TS} db missing, skip" >> "${LOG_DIR}/act.log"
else
  i=0
  while [ "${i}" -lt "${MAX_PER_TICK}" ]; do
    JOB_ROW="$(sqlite3 -separator $'\t' "${DB_PATH}" "SELECT job_key, kind, payload_json FROM jobs WHERE status='queued' AND next_run_utc <= strftime('%Y-%m-%dT%H:%M:%SZ','now') ORDER BY next_run_utc ASC LIMIT 1;")"
    if [ -z "${JOB_ROW}" ]; then
      break
    fi

    JOB_KEY="$(printf "%s" "${JOB_ROW}" | awk -F$'\t' '{print $1}')"
    KIND="$(printf "%s" "${JOB_ROW}" | awk -F$'\t' '{print $2}')"
    PAYLOAD="$(printf "%s" "${JOB_ROW}" | awk -F$'\t' '{print $3}')"

    # Lease acquire (idempotent): flip queued->running
    sqlite3 "${DB_PATH}" <<SQL
UPDATE jobs
SET status='running',
    attempt=attempt+1,
    started_utc=strftime('%Y-%m-%dT%H:%M:%SZ','now'),
    lease_until_utc=strftime('%Y-%m-%dT%H:%M:%SZ','now','+900 seconds'),
    last_error=NULL
WHERE job_key='${JOB_KEY}' AND status='queued';
SQL

    echo "[act] ${TS} running job=${JOB_KEY} kind=${KIND}" >> "${LOG_DIR}/act.log"
    OUT_FILE="${RUN_DIR}/job_${TS}.log"
    bash "$(dirname "$0")/job_run.sh" "${JOB_KEY}" "${KIND}" "${PAYLOAD}" > "${OUT_FILE}" 2>&1

    RESULT_LINE="$(tail -n 1 "${OUT_FILE}" 2>/dev/null)"
    RESULT="$(printf "%s" "${RESULT_LINE}" | sed -n 's/^CAPSULE_RESULT=//p')"
    if [ -z "${RESULT}" ]; then
      RESULT="failed"
    fi

    if [ "${RESULT}" = "succeeded" ]; then
      sqlite3 "${DB_PATH}" <<SQL
UPDATE jobs
SET status='succeeded',
    finished_utc=strftime('%Y-%m-%dT%H:%M:%SZ','now'),
    lease_until_utc=NULL
WHERE job_key='${JOB_KEY}';
SQL
    elif [ "${RESULT}" = "blocked" ]; then
      sqlite3 "${DB_PATH}" <<SQL
UPDATE jobs
SET status='blocked',
    finished_utc=strftime('%Y-%m-%dT%H:%M:%SZ','now'),
    lease_until_utc=NULL,
    last_error=COALESCE(last_error,'') || '\n[blocked] manual attention required'
WHERE job_key='${JOB_KEY}';
SQL
    else
      # retry with backoff, attempt-based
      sqlite3 "${DB_PATH}" <<SQL
UPDATE jobs
SET status=CASE
      WHEN attempt >= 3 THEN 'blocked'
      ELSE 'queued'
    END,
    finished_utc=strftime('%Y-%m-%dT%H:%M:%SZ','now'),
    lease_until_utc=NULL,
    next_run_utc=CASE
      WHEN attempt = 1 THEN strftime('%Y-%m-%dT%H:%M:%SZ','now','+60 seconds')
      WHEN attempt = 2 THEN strftime('%Y-%m-%dT%H:%M:%SZ','now','+300 seconds')
      ELSE strftime('%Y-%m-%dT%H:%M:%SZ','now','+1800 seconds')
    END,
    last_error=COALESCE(last_error,'') || '\n[failed] see log: ${OUT_FILE}'
WHERE job_key='${JOB_KEY}';
SQL
    fi

    i=$((i+1))
  done

  echo "[act] ${TS} processed=${i}" >> "${LOG_DIR}/act.log"
fi
