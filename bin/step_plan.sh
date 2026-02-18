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
WORKLOAD_PROFILE="${WORKLOAD_PROFILE:-sns}"

mkdir -p "${LOG_DIR}"

if [ ! -f "${DB_PATH}" ]; then
  echo "[plan] ${TS} db missing, skip" >> "${LOG_DIR}/plan.log"
else
  # Daily keys (LOCAL date/hour bucket)
  if [ -z "${LOCAL_TZ:-}" ]; then
    LOCAL_TZ="Asia/Tokyo"
  fi
  DAY="$(TZ="${LOCAL_TZ}" date +%Y-%m-%d)"
  HOUR="$(TZ="${LOCAL_TZ}" date +%H)"
  MIN="$(TZ="${LOCAL_TZ}" date +%M)" 

  # 15-min bucket for CI summaries
  MIN_BUCKET=$(( (10#$MIN / 15) * 15 ))
  MIN_BUCKET_FMT="$(printf "%02d" "${MIN_BUCKET}")"

  if [ "${WORKLOAD_PROFILE}" = "dev" ]; then
    # 1) Life daily brief (queued at/after 07:00 LOCAL)
    if [ "${HOUR}" -ge 7 ]; then
      sqlite3 "${DB_PATH}" <<SQL
INSERT INTO jobs (job_key, kind, status, attempt, next_run_utc, payload_json)
VALUES ('life_daily_brief@${DAY}', 'life_daily_brief', 'queued', 0, strftime('%Y-%m-%dT%H:%M:%SZ','now'), '{}')
ON CONFLICT(job_key) DO NOTHING;
SQL
    fi

    # 2) Dev PR pack (queued at/after 09:00 LOCAL)
    if [ "${HOUR}" -ge 9 ]; then
      sqlite3 "${DB_PATH}" <<SQL
INSERT INTO jobs (job_key, kind, status, attempt, next_run_utc, payload_json)
VALUES ('dev_pr_pack@${DAY}', 'dev_pr_pack', 'queued', 0, strftime('%Y-%m-%dT%H:%M:%SZ','now'), '{}')
ON CONFLICT(job_key) DO NOTHING;
SQL
    fi

    # 3) Brainlab eval (hourly)
    sqlite3 "${DB_PATH}" <<SQL
INSERT INTO jobs (job_key, kind, status, attempt, next_run_utc, payload_json)
VALUES ('brainlab_run_eval@${DAY}T${HOUR}', 'brainlab_run_eval', 'queued', 0, strftime('%Y-%m-%dT%H:%M:%SZ','now'), '{}')
ON CONFLICT(job_key) DO NOTHING;
SQL

    # 4) CI summary (every 15 min bucket)
    sqlite3 "${DB_PATH}" <<SQL
INSERT INTO jobs (job_key, kind, status, attempt, next_run_utc, payload_json)
VALUES ('dev_ci_summary@${DAY}T${HOUR}:${MIN_BUCKET_FMT}', 'dev_ci_summary', 'queued', 0, strftime('%Y-%m-%dT%H:%M:%SZ','now'), '{}')
ON CONFLICT(job_key) DO NOTHING;
SQL
  else
    HOUR_NUM=$((10#${HOUR}))
    SHORT_VIDEO_INTERVAL_HOURS="${SHORT_VIDEO_INTERVAL_HOURS:-2}"
    if [ "${SHORT_VIDEO_INTERVAL_HOURS}" -le 0 ] 2>/dev/null; then
      SHORT_VIDEO_INTERVAL_HOURS=2
    fi

    # SNS niche scan (hourly)
    sqlite3 "${DB_PATH}" <<SQL
INSERT INTO jobs (job_key, kind, status, attempt, next_run_utc, payload_json)
VALUES ('sns_niche_scan@${DAY}T${HOUR}', 'sns_niche_scan', 'queued', 0, strftime('%Y-%m-%dT%H:%M:%SZ','now'), '{}')
ON CONFLICT(job_key) DO NOTHING;
SQL

    # 1-minute short video pack (every N hours)
    if [ $((HOUR_NUM % SHORT_VIDEO_INTERVAL_HOURS)) -eq 0 ]; then
      sqlite3 "${DB_PATH}" <<SQL
INSERT INTO jobs (job_key, kind, status, attempt, next_run_utc, payload_json)
VALUES ('sns_short_video_pack@${DAY}T${HOUR}', 'sns_short_video_pack', 'queued', 0, strftime('%Y-%m-%dT%H:%M:%SZ','now'), '{}')
ON CONFLICT(job_key) DO NOTHING;
SQL
    fi
  fi

  echo "[plan] ${TS} ok day=${DAY} profile=${WORKLOAD_PROFILE}" >> "${LOG_DIR}/plan.log"
fi
