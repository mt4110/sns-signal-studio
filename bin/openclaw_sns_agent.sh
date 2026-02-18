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

OPENCLAW_CMD="${OPENCLAW_CMD:-openclaw}"
OPENCLAW_AGENT_ID="${OPENCLAW_AGENT_ID:-main}"
OPENCLAW_SESSION_ID="${OPENCLAW_SESSION_ID:-}"
OPENCLAW_TIMEOUT_SECONDS="${OPENCLAW_TIMEOUT_SECONDS:-240}"
SNS_SOURCES="${SNS_SOURCES:-x,youtube,tiktok}"
SNS_KEYWORDS="${SNS_KEYWORDS:-}"
SNS_MIN_FINDINGS="${SNS_MIN_FINDINGS:-12}"
TARGET_MARKET="${TARGET_MARKET:-jp}"
OUTPUT_LANGUAGE="${OUTPUT_LANGUAGE:-ja}"
INBOX_DIR="${CAPSULE_DIR}/ingest/inbox"
LOG_DIR="${CAPSULE_DIR}/logs"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_FILE="${INBOX_DIR}/openclaw_sns_${STAMP}.jsonl"
AGENT_LOG="${LOG_DIR}/openclaw_sns_agent.log"

mkdir -p "${INBOX_DIR}" "${LOG_DIR}"

if ! command -v "${OPENCLAW_CMD}" >/dev/null 2>&1; then
  echo "[openclaw_sns_agent] command not found: ${OPENCLAW_CMD}"
  echo "Install openclaw first, then run again."
  exit 1
fi

PROMPT="あなたはSNSトレンドを収集するリサーチエージェントです。\n"
PROMPT+="対象ソース: ${SNS_SOURCES}。\n"
PROMPT+="対象市場: ${TARGET_MARKET}（日本市場を最優先）。\n"
PROMPT+="出力言語: ${OUTPUT_LANGUAGE}。\n"
PROMPT+="目的: 1分ショート動画向けに『伸びそう × 競合が少ない』ニッチを抽出する。\n"
PROMPT+="キーワード指定がある場合は最優先: ${SNS_KEYWORDS}。\n"
PROMPT+="最低 ${SNS_MIN_FINDINGS} 件を収集し、このローカルファイルへ JSONL で保存: ${OUT_FILE}。\n"
PROMPT+="各行は source, kind, dedup_key, payload を必須とする。\n"
PROMPT+="payload には最低限 topic, title, description, creator/channel, views, likes, comments, shares, url, ts_utc を含める。\n"
PROMPT+="可能なら payload に market, language, competition_hint, growth_hint, format_hint も追加する。\n"
PROMPT+="source は必ず x / youtube / tiktok のいずれかにする。\n"
PROMPT+="404/403/ブロックされたページは即スキップして別ソースを優先する。\n"
PROMPT+="自動投稿や送信は禁止。読み取りと JSONL 保存のみ。"

if [ -z "${OPENCLAW_SESSION_ID}" ]; then
  if command -v uuidgen >/dev/null 2>&1; then
    OPENCLAW_SESSION_ID="$(uuidgen | tr '[:upper:]' '[:lower:]')"
  else
    OPENCLAW_SESSION_ID="$(date -u +%s)-$$"
  fi
fi

set +e
AGENT_OUT="$("${OPENCLAW_CMD}" agent --session-id "${OPENCLAW_SESSION_ID}" --agent "${OPENCLAW_AGENT_ID}" --thinking high --timeout "${OPENCLAW_TIMEOUT_SECONDS}" --json --message "${PROMPT}" 2>&1)"
AGENT_RC=$?
set -e
printf "%s\n" "${AGENT_OUT}"

WEB_FETCH_FAIL_COUNT="$(printf "%s\n" "${AGENT_OUT}" | grep -c '\[tools\] web_fetch failed' || true)"
GATEWAY_FALLBACK_COUNT="$(printf "%s\n" "${AGENT_OUT}" | grep -c 'Gateway agent failed; falling back to embedded' || true)"
{
  echo "[openclaw_sns_agent] ts=${STAMP} rc=${AGENT_RC} session=${OPENCLAW_SESSION_ID}"
  echo "[openclaw_sns_agent] out_file=${OUT_FILE}"
  echo "[openclaw_sns_agent] web_fetch_failed=${WEB_FETCH_FAIL_COUNT} gateway_fallback=${GATEWAY_FALLBACK_COUNT}"
} >> "${AGENT_LOG}"

if [ "${AGENT_RC}" -ne 0 ]; then
  echo "[openclaw_sns_agent] run failed. Check agent/auth setup."
  echo "  - agent id: ${OPENCLAW_AGENT_ID}"
  echo "  - list agents: openclaw agents list"
  echo "  - configure auth: openclaw onboard or set provider API key"
  exit 1
fi

AGENT_JSON="$(printf "%s\n" "${AGENT_OUT}" | sed -n '/^{/,$p')"
if [ -n "${AGENT_JSON}" ] && command -v jq >/dev/null 2>&1; then
  FIRST_TEXT="$(printf "%s\n" "${AGENT_JSON}" | jq -r '.payloads[0].text // ""' 2>/dev/null || true)"
  if printf "%s" "${FIRST_TEXT}" | grep -Eiq 'LLM request rejected|authentication_error|credit balance|invalid bearer token|invalid x-api-key'; then
    echo "[openclaw_sns_agent] agent response indicates failure."
    echo "  - message: ${FIRST_TEXT}"
    exit 1
  fi
fi

if [ ! -s "${OUT_FILE}" ]; then
  echo "[openclaw_sns_agent] output file not created: ${OUT_FILE}"
  echo "[openclaw_sns_agent] status=failed reason=no_output_file" >> "${AGENT_LOG}"
  exit 1
fi

echo "[openclaw_sns_agent] status=succeeded output_file=${OUT_FILE}" >> "${AGENT_LOG}"
echo "[openclaw_sns_agent] requested crawl -> ${OUT_FILE}"
