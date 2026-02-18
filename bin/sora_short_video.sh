#!/usr/bin/env bash

if [ -f "$(dirname "$0")/lib_env.sh" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/lib_env.sh"
  bootstrap_nix_env || true
fi

set -euo pipefail

OPENAI_API_KEY_RUNTIME="${OPENAI_API_KEY:-}"

if [ -f "$(dirname "$0")/../config/capsule.env" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/../config/capsule.env"
fi

if [ -n "${OPENAI_API_KEY_RUNTIME}" ]; then
  OPENAI_API_KEY="${OPENAI_API_KEY_RUNTIME}"
fi

if [ -z "${CAPSULE_DIR:-}" ]; then
  CAPSULE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
fi

if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
  echo "[sora_short_video] curl/jq/python3 are required"
  exit 1
fi

if [ -z "${OPENAI_API_KEY:-}" ]; then
  echo "[sora_short_video] OPENAI_API_KEY is not set"
  exit 1
fi

INPUT_MD="${1:-}"
IDEA_INDEX="${IDEA_INDEX:-1}"
TARGET_MARKET="${TARGET_MARKET:-jp}"
OUTPUT_LANGUAGE="${OUTPUT_LANGUAGE:-ja}"

SORA_MODEL="${SORA_MODEL:-sora-2}"
SORA_SECONDS="${SORA_SECONDS:-8}"
SORA_SIZE="${SORA_SIZE:-720x1280}"
SORA_MAX_POLLS="${SORA_MAX_POLLS:-40}"
SORA_POLL_INTERVAL_SEC="${SORA_POLL_INTERVAL_SEC:-15}"
SORA_PARALLELISM="${SORA_PARALLELISM:-auto}"
SORA_TAKE_MULTIPLIER="${SORA_TAKE_MULTIPLIER:-1.5}"

if [ -z "${INPUT_MD}" ]; then
  INPUT_MD="$(ls -1t "${CAPSULE_DIR}/artifacts/sns/short_video_packs/"*.md 2>/dev/null | head -n 1 || true)"
fi

if [ -z "${INPUT_MD}" ] || [ ! -f "${INPUT_MD}" ]; then
  echo "[sora_short_video] short_video_pack markdown not found"
  exit 1
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_DIR="${CAPSULE_DIR}/artifacts/sns/videos/sora_${STAMP}"
CLIP_DIR="${OUT_DIR}/clips"
mkdir -p "${CLIP_DIR}" "${CAPSULE_DIR}/logs"
PLAN_JSON="${OUT_DIR}/scene_plan.json"
META_TXT="${OUT_DIR}/meta.txt"
FFMPEG_LOG="${CAPSULE_DIR}/logs/sora_short_video.log"
touch "${FFMPEG_LOG}"

log() {
  printf "[sora_short_video] %s\n" "$1" | tee -a "${FFMPEG_LOG}"
}

log "start stamp=${STAMP} model=${SORA_MODEL} size=${SORA_SIZE} seconds=${SORA_SECONDS}"

python3 - "${INPUT_MD}" "${IDEA_INDEX}" "${TARGET_MARKET}" "${OUTPUT_LANGUAGE}" "${PLAN_JSON}" <<'PY'
import json
import re
import sys
from pathlib import Path

input_md = Path(sys.argv[1])
idea_index = int(sys.argv[2])
market = sys.argv[3]
lang = sys.argv[4]
out_json = Path(sys.argv[5])

text = input_md.read_text(encoding="utf-8")
lines = text.splitlines()

idea_heading_en = re.compile(r"^##\s+Video Idea\s+(\d+):\s*(.+?)\s*$")
idea_heading_ja = re.compile(r"^##\s+企画\s+(\d+):\s*(.+?)\s*$")
idea_heading_generic = re.compile(r"^##\s+Idea\s+(\d+):\s*(.+?)\s*$")
hook_en = re.compile(r"^\*\*Hook:\*\*\s*(.+?)\s*$")
hook_ja = re.compile(r"^\-\s+Hook\s+\(0-5秒\):\s*[「\"]?(.+?)[」\"]?\s*$")
scene_ja = re.compile(r"^\-\s+Scene\s+(\d+)\s+\((\d+)\-(\d+)秒\):\s*(.+?)\s*$")
scene_en = re.compile(r"^\-\s+\*\*(\d+)\-(\d+)s:\*\*\s*(.+?)\s*$")

sections = []
cur = None
for line in lines:
    s = line.strip()
    m = idea_heading_en.match(s) or idea_heading_ja.match(s) or idea_heading_generic.match(s)
    if m:
        if cur:
            sections.append(cur)
        cur = {"idx": int(m.group(1)), "title": m.group(2).strip(), "hook": "", "scenes": []}
        continue
    if cur is None:
        continue
    hm = hook_en.match(s) or hook_ja.match(s)
    if hm:
        cur["hook"] = hm.group(1).strip().strip('"')
        continue
    sm = scene_ja.match(s)
    if sm:
        cur["scenes"].append((int(sm.group(2)), int(sm.group(3)), sm.group(4).strip()))
        continue
    se = scene_en.match(s)
    if se:
        cur["scenes"].append((int(se.group(1)), int(se.group(2)), se.group(3).strip()))

if cur:
    sections.append(cur)
if not sections:
    raise SystemExit("no idea section found")

picked = next((x for x in sections if x["idx"] == idea_index), sections[0])
title = picked["title"] or "short video"
hook = picked["hook"] or "first 5 seconds must stop the scroll"
scenes = picked["scenes"][:5]
if not scenes:
    scenes = [
        (0, 5, "Strong opening visual"),
        (5, 20, "Context and setup"),
        (20, 45, "Main demonstration"),
        (45, 55, "Evidence and result"),
        (55, 60, "Call to action"),
    ]

prompts = []
for i, (_, _, body) in enumerate(scenes, start=1):
    # Tuning point for OSS users:
    # this scene prompt controls realism, language context, and caption-friendly framing.
    prompts.append(
        {
            "scene_index": i,
            "prompt": (
                f"Market: {market}. Language context: {lang}. "
                f"Vertical short-form social video, ultra-clear smartphone realism, natural motion, no logos. "
                f"Theme: {title}. Scene objective: {body}. "
                f"Opening energy should match this hook: {hook}. "
                f"Keep composition simple for Japanese text overlay and animated captions."
            ),
        }
    )

out_json.write_text(
    json.dumps(
        {
            "source": str(input_md),
            "idea_index": picked["idx"],
            "title": title,
            "hook": hook,
            "market": market,
            "language": lang,
            "scenes": prompts,
        },
        ensure_ascii=False,
        indent=2,
    ),
    encoding="utf-8",
)
PY

scene_count="$(jq '.scenes | length' "${PLAN_JSON}")"
if [ "${scene_count}" -le 0 ]; then
  echo "[sora_short_video] no scene prompts generated"
  exit 1
fi

: > "${OUT_DIR}/clips_concat.txt"

if [ "${SORA_PARALLELISM}" -le 0 ] 2>/dev/null; then
  SORA_PARALLELISM=1
fi
if [ "${SORA_PARALLELISM}" = "auto" ]; then
  cpu_cores=1
  if command -v nproc >/dev/null 2>&1; then
    cpu_cores="$(nproc)"
  elif command -v sysctl >/dev/null 2>&1; then
    cpu_cores="$(sysctl -n hw.logicalcpu 2>/dev/null || echo 1)"
  fi
  if [ "${cpu_cores}" -le 0 ] 2>/dev/null; then
    cpu_cores=1
  fi
  SORA_PARALLELISM=$((cpu_cores / 2))
  if [ "${SORA_PARALLELISM}" -le 0 ]; then
    SORA_PARALLELISM=1
  fi
fi
if [ "${SORA_PARALLELISM}" -gt "${scene_count}" ]; then
  SORA_PARALLELISM="${scene_count}"
fi

process_scene() {
  _idx="$1"
  _scene_no=$((_idx + 1))
  _prompt="$(jq -r ".scenes[${_idx}].prompt" "${PLAN_JSON}")"
  log "scene=${_scene_no} creating job"

  _create_resp="$(
    curl -sS -X POST "https://api.openai.com/v1/videos" \
      -H "Authorization: Bearer ${OPENAI_API_KEY}" \
      -F "model=${SORA_MODEL}" \
      -F "seconds=${SORA_SECONDS}" \
      -F "size=${SORA_SIZE}" \
      -F "prompt=${_prompt}"
  )"
  _video_id="$(printf "%s" "${_create_resp}" | jq -r '.id // empty')"
  if [ -z "${_video_id}" ]; then
    log "scene=${_scene_no} create failed: ${_create_resp}"
    return 1
  fi

  _status="queued"
  _poll=0
  while [ "${_poll}" -lt "${SORA_MAX_POLLS}" ]; do
    _status_resp="$(curl -sS -H "Authorization: Bearer ${OPENAI_API_KEY}" "https://api.openai.com/v1/videos/${_video_id}")"
    _status="$(printf "%s" "${_status_resp}" | jq -r '.status // "unknown"')"
    if [ "${_status}" = "completed" ]; then
      break
    fi
    if [ "${_status}" = "failed" ]; then
      log "scene=${_scene_no} failed id=${_video_id} resp=${_status_resp}"
      return 1
    fi
    sleep "${SORA_POLL_INTERVAL_SEC}"
    _poll=$((_poll + 1))
  done

  if [ "${_status}" != "completed" ]; then
    log "scene=${_scene_no} timeout id=${_video_id}"
    return 1
  fi
  log "scene=${_scene_no} completed id=${_video_id}"

  _clip_path="${CLIP_DIR}/scene_$(printf '%02d' "${_scene_no}").mp4"
  curl -sS -L \
    -H "Authorization: Bearer ${OPENAI_API_KEY}" \
    "https://api.openai.com/v1/videos/${_video_id}/content" \
    -o "${_clip_path}"
  if [ ! -s "${_clip_path}" ]; then
    log "scene=${_scene_no} empty clip download id=${_video_id}"
    return 1
  fi
  return 0
}

log "parallel scenes=${scene_count} parallelism=${SORA_PARALLELISM}"

_batch_running=0
_failed=0
for i in $(seq 0 $((scene_count - 1))); do
  process_scene "${i}" &
  _batch_running=$((_batch_running + 1))
  if [ "${_batch_running}" -ge "${SORA_PARALLELISM}" ]; then
    if ! wait; then
      _failed=1
    fi
    _batch_running=0
  fi
done
if [ "${_batch_running}" -gt 0 ]; then
  if ! wait; then
    _failed=1
  fi
fi
if [ "${_failed}" -ne 0 ]; then
  log "one or more scenes failed"
  exit 1
fi

for scene_no in $(seq 1 "${scene_count}"); do
  clip_path="${CLIP_DIR}/scene_$(printf '%02d' "${scene_no}").mp4"
  if [ ! -s "${clip_path}" ]; then
    log "missing clip file: ${clip_path}"
    exit 1
  fi
  esc_clip="${clip_path//\'/\'\\\'\'}"
  printf "file '%s'\n" "${esc_clip}" >> "${OUT_DIR}/clips_concat.txt"
done

FINAL_MP4="${OUT_DIR}/short_sora_${STAMP}.mp4"
if ! ffmpeg -y \
  -f concat -safe 0 -i "${OUT_DIR}/clips_concat.txt" \
  -f lavfi -i "anullsrc=channel_layout=stereo:sample_rate=48000" \
  -c:v libx264 \
  -preset veryfast \
  -crf 22 \
  -pix_fmt yuv420p \
  -c:a aac \
  -b:a 128k \
  -shortest \
  -movflags +faststart \
  "${FINAL_MP4}" >> "${FFMPEG_LOG}" 2>&1; then
  log "final concat failed. log=${FFMPEG_LOG}"
  tail -n 40 "${FFMPEG_LOG}" || true
  exit 1
fi

# rough estimate from official price tiers
rate_per_sec="0.10"
if [ "${SORA_MODEL}" = "sora-2-pro" ] && [ "${SORA_SIZE}" = "720x1280" ]; then
  rate_per_sec="0.30"
elif [ "${SORA_MODEL}" = "sora-2-pro" ] && [ "${SORA_SIZE}" = "1024x1792" ]; then
  rate_per_sec="0.50"
fi
gen_seconds="$(python3 - <<PY
scene_count=${scene_count}
sec=float("${SORA_SECONDS}")
print(scene_count*sec)
PY
)"
estimated_usd="$(python3 - <<PY
rate=float("${rate_per_sec}")
sec=float("${gen_seconds}")
mult=float("${SORA_TAKE_MULTIPLIER}")
print(f"{rate*sec*mult:.2f}")
PY
)"

{
  echo "source_md=${INPUT_MD}"
  echo "idea_index=${IDEA_INDEX}"
  echo "model=${SORA_MODEL}"
  echo "size=${SORA_SIZE}"
  echo "seconds_per_scene=${SORA_SECONDS}"
  echo "scene_count=${scene_count}"
  echo "generated_seconds=${gen_seconds}"
  echo "estimated_cost_usd=${estimated_usd}"
  echo "final_mp4=${FINAL_MP4}"
} > "${META_TXT}"

log "final=${FINAL_MP4}"
log "meta=${META_TXT}"
