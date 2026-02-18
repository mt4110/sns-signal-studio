#!/usr/bin/env bash

if [ -f "$(dirname "$0")/lib_env.sh" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/lib_env.sh"
  bootstrap_nix_env || true
fi

set -euo pipefail

if [ -f "$(dirname "$0")/../config/capsule.env" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/../config/capsule.env"
fi

if [ -z "${CAPSULE_DIR:-}" ]; then
  CAPSULE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
fi

MAX_TICK_AGE_MIN="${MAX_TICK_AGE_MIN:-30}"
MAX_CRAWL_AGE_MIN="${MAX_CRAWL_AGE_MIN:-180}"
MAX_NICHE_AGE_MIN="${MAX_NICHE_AGE_MIN:-180}"
MAX_SHORT_VIDEO_AGE_MIN="${MAX_SHORT_VIDEO_AGE_MIN:-240}"
MAX_DOWNSTREAM_LAG_SEC="${MAX_DOWNSTREAM_LAG_SEC:-900}"
MAX_SHORT_LAG_SEC="${MAX_SHORT_LAG_SEC:-10800}"
STRICT_WARNINGS="${STRICT_WARNINGS:-off}"

DB_PATH="${CAPSULE_DIR}/state/capsule.sqlite"
RUN_DIR="${CAPSULE_DIR}/run"
LOG_DIR="${CAPSULE_DIR}/logs"
INGEST_DONE_DIR="${CAPSULE_DIR}/ingest/processed"
NICHE_DIR="${CAPSULE_DIR}/artifacts/sns/niche_reports"
SHORT_DIR="${CAPSULE_DIR}/artifacts/sns/short_video_packs"
REPORT_DIR="${CAPSULE_DIR}/artifacts/health"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REPORT_FILE="${REPORT_DIR}/sns_healthcheck_${STAMP}.md"

mkdir -p "${REPORT_DIR}"

failures=0
warnings=0
checks=0
report_lines=()

pass() {
  checks=$((checks + 1))
  report_lines+=("PASS | $1")
}

warn() {
  checks=$((checks + 1))
  warnings=$((warnings + 1))
  report_lines+=("WARN | $1")
}

fail() {
  checks=$((checks + 1))
  failures=$((failures + 1))
  report_lines+=("FAIL | $1")
}

epoch_now() {
  date +%s
}

file_mtime_epoch() {
  _file="$1"
  if [ ! -e "${_file}" ]; then
    return 1
  fi
  if stat -f %m "${_file}" >/dev/null 2>&1; then
    stat -f %m "${_file}"
  else
    stat -c %Y "${_file}"
  fi
}

age_minutes() {
  _epoch="$1"
  _now="$(epoch_now)"
  if [ "${_epoch}" -gt "${_now}" ]; then
    echo 0
  else
    echo $(( (_now - _epoch) / 60 ))
  fi
}

latest_file_by_glob() {
  _glob="$1"
  # shellcheck disable=SC2086
  ls -1t ${_glob} 2>/dev/null | head -n 1 || true
}

heartbeat_file="${RUN_DIR}/heartbeat.tick"
if [ -f "${heartbeat_file}" ]; then
  hb_epoch="$(file_mtime_epoch "${heartbeat_file}" || true)"
  if [ -n "${hb_epoch}" ]; then
    hb_age_min="$(age_minutes "${hb_epoch}")"
    if [ "${hb_age_min}" -le "${MAX_TICK_AGE_MIN}" ]; then
      pass "scheduler heartbeat fresh (${hb_age_min} min old)"
    else
      fail "scheduler heartbeat stale (${hb_age_min} min old > ${MAX_TICK_AGE_MIN})"
    fi
  else
    fail "scheduler heartbeat mtime unavailable: ${heartbeat_file}"
  fi
else
  fail "scheduler heartbeat missing: ${heartbeat_file}"
fi

if [ -f "${DB_PATH}" ]; then
  pass "database exists: ${DB_PATH}"
  if command -v sqlite3 >/dev/null 2>&1; then
    blocked_jobs="$(sqlite3 "${DB_PATH}" "SELECT count(*) FROM jobs WHERE status='blocked';" 2>/dev/null || echo "0")"
    if [ "${blocked_jobs}" -eq 0 ]; then
      pass "blocked jobs = 0"
    else
      fail "blocked jobs detected: ${blocked_jobs}"
    fi

    stale_running="$(sqlite3 "${DB_PATH}" "SELECT count(*) FROM jobs WHERE status='running' AND lease_until_utc < strftime('%Y-%m-%dT%H:%M:%SZ','now');" 2>/dev/null || echo "0")"
    if [ "${stale_running}" -eq 0 ]; then
      pass "stale running jobs = 0"
    else
      fail "stale running jobs detected: ${stale_running}"
    fi
  else
    fail "sqlite3 not found"
  fi
else
  fail "database missing: ${DB_PATH}"
fi

latest_crawl="$(latest_file_by_glob "${INGEST_DONE_DIR}/*openclaw_sns_*.jsonl")"
latest_niche="$(latest_file_by_glob "${NICHE_DIR}/*.md")"
latest_short="$(latest_file_by_glob "${SHORT_DIR}/*.md")"

crawl_epoch=""
niche_epoch=""
short_epoch=""

if [ -n "${latest_crawl}" ] && [ -f "${latest_crawl}" ]; then
  crawl_epoch="$(file_mtime_epoch "${latest_crawl}" || true)"
  crawl_age_min="$(age_minutes "${crawl_epoch}")"
  if [ "${crawl_age_min}" -le "${MAX_CRAWL_AGE_MIN}" ]; then
    pass "crawler output fresh (${crawl_age_min} min): ${latest_crawl}"
  else
    fail "crawler output stale (${crawl_age_min} min > ${MAX_CRAWL_AGE_MIN}): ${latest_crawl}"
  fi
else
  fail "crawler output missing in ${INGEST_DONE_DIR}"
fi

if [ -n "${latest_niche}" ] && [ -f "${latest_niche}" ]; then
  niche_epoch="$(file_mtime_epoch "${latest_niche}" || true)"
  niche_age_min="$(age_minutes "${niche_epoch}")"
  if [ "${niche_age_min}" -le "${MAX_NICHE_AGE_MIN}" ]; then
    pass "niche report fresh (${niche_age_min} min): ${latest_niche}"
  else
    fail "niche report stale (${niche_age_min} min > ${MAX_NICHE_AGE_MIN}): ${latest_niche}"
  fi
else
  fail "niche report missing in ${NICHE_DIR}"
fi

if [ -n "${latest_short}" ] && [ -f "${latest_short}" ]; then
  short_epoch="$(file_mtime_epoch "${latest_short}" || true)"
  short_age_min="$(age_minutes "${short_epoch}")"
  if [ "${short_age_min}" -le "${MAX_SHORT_VIDEO_AGE_MIN}" ]; then
    pass "short-video pack fresh (${short_age_min} min): ${latest_short}"
  else
    fail "short-video pack stale (${short_age_min} min > ${MAX_SHORT_VIDEO_AGE_MIN}): ${latest_short}"
  fi
else
  fail "short-video pack missing in ${SHORT_DIR}"
fi

if [ -n "${crawl_epoch}" ] && [ -n "${niche_epoch}" ]; then
  lag_crawl_to_niche=$((crawl_epoch - niche_epoch))
  if [ "${lag_crawl_to_niche}" -le 0 ]; then
    pass "niche report is newer than crawler output by $((lag_crawl_to_niche * -1))s"
  elif [ "${lag_crawl_to_niche}" -le "${MAX_DOWNSTREAM_LAG_SEC}" ]; then
    pass "downstream lag crawl->niche ${lag_crawl_to_niche}s"
  else
    fail "downstream lag too large crawl->niche ${lag_crawl_to_niche}s (suspect ingest/plan/act)"
  fi
fi

if [ -n "${niche_epoch}" ] && [ -n "${short_epoch}" ]; then
  lag_niche_to_short=$((niche_epoch - short_epoch))
  if [ "${lag_niche_to_short}" -le 0 ]; then
    pass "short-video pack is as fresh as niche report"
  elif [ "${lag_niche_to_short}" -le "${MAX_SHORT_LAG_SEC}" ]; then
    warn "short-video pack lags niche by ${lag_niche_to_short}s (likely schedule interval)"
  else
    fail "short-video lag too large: ${lag_niche_to_short}s (suspect sns_short_video_pack path)"
  fi
fi

if command -v openclaw >/dev/null 2>&1; then
  pass "openclaw command found"
else
  fail "openclaw command not found"
fi

{
  echo "# SNS Healthcheck"
  echo ""
  echo "- UTC: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  echo "- CAPSULE_DIR: ${CAPSULE_DIR}"
  echo "- Checks: ${checks}"
  echo "- Failures: ${failures}"
  echo "- Warnings: ${warnings}"
  echo ""
  echo "## Results"
  printf "%s\n" "${report_lines[@]}"
} > "${REPORT_FILE}"

printf "%s\n" "${report_lines[@]}"
echo "[sns_healthcheck] report: ${REPORT_FILE}"
echo "[sns_healthcheck] summary: checks=${checks} failures=${failures} warnings=${warnings}"

if [ "${failures}" -gt 0 ]; then
  exit 1
fi

if [ "${STRICT_WARNINGS}" = "on" ] && [ "${warnings}" -gt 0 ]; then
  exit 2
fi

exit 0
