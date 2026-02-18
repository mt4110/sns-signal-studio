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

RUN_DIR="${CAPSULE_DIR}/run"
LOG_DIR="${CAPSULE_DIR}/logs"
STOP_FILE="${RUN_DIR}/STOP"
LOCK_DIR="${RUN_DIR}/lock.tick"
TS="$(date -u +%Y%m%dT%H%M%SZ)"

mkdir -p "${RUN_DIR}" "${LOG_DIR}"

if [ -f "${STOP_FILE}" ]; then
  echo "[tick] ${TS} STOP is set: ${STOP_FILE}" >> "${LOG_DIR}/tick.log"
else
  if mkdir "${LOCK_DIR}" 2>/dev/null; then
    echo "${TS}" > "${RUN_DIR}/heartbeat.tick"
    echo "[tick] ${TS} start" >> "${LOG_DIR}/tick.log"

    bash "$(dirname "$0")/db_init.sh" >> "${LOG_DIR}/tick.log" 2>&1
    bash "$(dirname "$0")/step_ingest.sh" >> "${LOG_DIR}/tick.log" 2>&1
    bash "$(dirname "$0")/step_plan.sh" >> "${LOG_DIR}/tick.log" 2>&1
    bash "$(dirname "$0")/step_act.sh" >> "${LOG_DIR}/tick.log" 2>&1
    bash "$(dirname "$0")/step_verify.sh" >> "${LOG_DIR}/tick.log" 2>&1

    echo "${TS}" > "${RUN_DIR}/heartbeat.tick"
    echo "[tick] ${TS} done" >> "${LOG_DIR}/tick.log"
    rmdir "${LOCK_DIR}" 2>/dev/null
  else
    echo "[tick] ${TS} lock exists: ${LOCK_DIR}" >> "${LOG_DIR}/tick.log"
  fi
fi
