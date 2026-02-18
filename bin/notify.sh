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

LOG_DIR="${CAPSULE_DIR}/logs"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "${LOG_DIR}"

TITLE="${1:-capsule}"
BODY="${2:-}"

# Always log
echo "[notify] ${TS} ${TITLE} ${BODY}" >> "${LOG_DIR}/notify.log"

# Optional: Discord webhook
if [ -n "${DISCORD_WEBHOOK_URL:-}" ]; then
  if command -v curl >/dev/null 2>&1; then
    curl -sS -X POST -H "Content-Type: application/json" \
      -d "{\"content\":\"[${TITLE}] ${BODY}\"}" \
      "${DISCORD_WEBHOOK_URL}" >> "${LOG_DIR}/notify.log" 2>&1
  fi
fi
