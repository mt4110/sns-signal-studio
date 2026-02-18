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

calc_sha256() {
  # usage: calc_sha256 <file>
  _f="$1"
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$_f" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$_f" | awk '{print $1}'
  else
    echo ""
  fi
}

AUDIT_DIR="${CAPSULE_DIR}/audit"
AUDIT_FILE="${AUDIT_DIR}/audit.tsv"
LOG_DIR="${CAPSULE_DIR}/logs"
TS_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

mkdir -p "${AUDIT_DIR}" "${LOG_DIR}"

ACTION="${1:-}"
KEY="${2:-}"
DETAIL="${3:-}"

if [ -z "${ACTION}" ]; then
  echo "[audit] missing action" >> "${LOG_DIR}/audit.log"
else
  PREV_HASH=""
  if [ -f "${AUDIT_FILE}" ]; then
    PREV_HASH="$(tail -n 1 "${AUDIT_FILE}" | awk -F'\t' '{print $6}')"
  fi

  LINE_RAW="${TS_UTC}\t${ACTION}\t${KEY}\t${DETAIL}\t${PREV_HASH}"
  TMP="${AUDIT_DIR}/.audit_line_tmp.txt"
  printf "%s" "${LINE_RAW}" > "${TMP}"
  LINE_HASH="$(calc_sha256 "${TMP}")"
  rm -f "${TMP}"

  printf "%s\t%s\n" "${LINE_RAW}" "${LINE_HASH}" >> "${AUDIT_FILE}"
fi
