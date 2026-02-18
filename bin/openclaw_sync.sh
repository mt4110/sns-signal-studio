#!/usr/bin/env bash

if [ -f "$(dirname "$0")/lib_env.sh" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/lib_env.sh"
  bootstrap_nix_env || true
fi

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TARGET_DIR="${ROOT_DIR}/vendor/openclaw"
REPO_URL="https://github.com/openclaw/openclaw"

mkdir -p "${ROOT_DIR}/vendor"

if [ -d "${TARGET_DIR}/.git" ]; then
  echo "[openclaw_sync] updating ${TARGET_DIR}"
  git -C "${TARGET_DIR}" pull --ff-only
else
  echo "[openclaw_sync] cloning ${REPO_URL} -> ${TARGET_DIR}"
  git clone --depth 1 "${REPO_URL}" "${TARGET_DIR}"
fi

echo "[openclaw_sync] done"
