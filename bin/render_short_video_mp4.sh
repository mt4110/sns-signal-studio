#!/usr/bin/env bash

if [ -f "$(dirname "$0")/lib_env.sh" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/lib_env.sh"
  bootstrap_nix_env || true
fi

set -euo pipefail

# Load config if present
if [ -f "$(dirname "$0")/../config/capsule.env" ]; then
  # shellcheck disable=SC1091
  . "$(dirname "$0")/../config/capsule.env"
fi

# Default CAPSULE_DIR
if [ -z "${CAPSULE_DIR:-}" ]; then
  CAPSULE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
fi

INPUT_MD="${1:-}"
IDEA_INDEX="${IDEA_INDEX:-1}"
WIDTH="${VIDEO_WIDTH:-1080}"
HEIGHT="${VIDEO_HEIGHT:-1920}"
FPS="${VIDEO_FPS:-30}"
DURATION="${VIDEO_DURATION:-60}"
VIDEO_PRESET="${VIDEO_PRESET:-veryfast}"
VIDEO_CRF="${VIDEO_CRF:-24}"

if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "[render_short_video_mp4] ffmpeg not found"
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "[render_short_video_mp4] python3 not found"
  exit 1
fi

if [ -z "${INPUT_MD}" ]; then
  INPUT_MD="$(ls -1t "${CAPSULE_DIR}/artifacts/sns/short_video_packs/"*.md 2>/dev/null | head -n 1 || true)"
fi

if [ -z "${INPUT_MD}" ] || [ ! -f "${INPUT_MD}" ]; then
  echo "[render_short_video_mp4] short_video_pack markdown not found"
  exit 1
fi

OUT_DIR="${CAPSULE_DIR}/artifacts/sns/videos"
mkdir -p "${OUT_DIR}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT_MP4="${OUT_DIR}/short_${STAMP}.mp4"
OUT_META="${OUT_DIR}/short_${STAMP}.txt"
TMP_DIR="${CAPSULE_DIR}/run/render_${STAMP}_$$"
mkdir -p "${TMP_DIR}"
SCENE_DIR="${TMP_DIR}/scenes"
SCENE_MANIFEST="${TMP_DIR}/scene_manifest.tsv"
CLIP_DIR="${TMP_DIR}/clips"
CLIP_CONCAT="${TMP_DIR}/clip_concat.txt"
FFMPEG_LOG="${CAPSULE_DIR}/logs/render_short_video_mp4.log"

if ! python3 - <<'PY' >/dev/null 2>&1
from PIL import Image  # noqa: F401
PY
then
  echo "[render_short_video_mp4] Pillow not found. Run: nix develop"
  exit 1
fi

python3 - "${INPUT_MD}" "${IDEA_INDEX}" "${DURATION}" "${WIDTH}" "${HEIGHT}" "${SCENE_DIR}" "${SCENE_MANIFEST}" "${OUT_META}" <<'PY'
import re
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

input_md = Path(sys.argv[1])
idea_index = int(sys.argv[2])
duration = int(sys.argv[3])
width = int(sys.argv[4])
height = int(sys.argv[5])
scene_dir = Path(sys.argv[6])
manifest_path = Path(sys.argv[7])
meta_path = Path(sys.argv[8])

text = input_md.read_text(encoding="utf-8")
lines = text.splitlines()

idea_heading_en = re.compile(r"^##\s+Video Idea\s+(\d+):\s*(.+?)\s*$")
idea_heading_ja = re.compile(r"^##\s+企画\s+(\d+):\s*(.+?)\s*$")
idea_heading_generic = re.compile(r"^##\s+Idea\s+(\d+):\s*(.+?)\s*$")
timeline_item = re.compile(r"^\-\s+\*\*(\d+)\-(\d+)s:\*\*\s*(.+?)\s*$")
timeline_item_ja = re.compile(r"^\-\s+Scene\s+\d+\s+\((\d+)\-(\d+)秒\):\s*(.+?)\s*$")
hook_line = re.compile(r"^\*\*Hook:\*\*\s*(.+?)\s*$")
hook_line_ja = re.compile(r"^\-\s+Hook\s+\(0-5秒\):\s*[「\"]?(.+?)[」\"]?\s*$")

sections = []
current = None
for line in lines:
    stripped = line.strip()
    m = idea_heading_en.match(stripped) or idea_heading_ja.match(stripped) or idea_heading_generic.match(stripped)
    if m:
        if current is not None:
            sections.append(current)
        current = {
            "idx": int(m.group(1)),
            "title": m.group(2).strip(),
            "hook": "",
            "timeline": [],
        }
        continue
    if current is None:
        continue
    hm = hook_line.match(stripped) or hook_line_ja.match(stripped)
    if hm:
        current["hook"] = hm.group(1).strip().strip('"')
        continue
    tm = timeline_item.match(stripped) or timeline_item_ja.match(stripped)
    if tm:
        s = int(tm.group(1))
        e = int(tm.group(2))
        txt = tm.group(3).strip()
        current["timeline"].append((s, e, txt))

if current is not None:
    sections.append(current)

if not sections:
    raise SystemExit("no video idea sections found")

selected = None
for sec in sections:
    if sec["idx"] == idea_index:
        selected = sec
        break
if selected is None:
    selected = sections[0]

title = selected["title"] or "Short Video"
hook = selected["hook"] or "Watch this 60-second breakdown."
timeline = selected["timeline"]

if not timeline:
    timeline = [
        (0, 5, "Hook"),
        (5, 20, "Core point"),
        (20, 45, "Demonstration"),
        (45, 55, "Results"),
        (55, 60, "Call to action"),
    ]

entries = []
entries.append((0, min(4, duration), title))
entries.append((4, min(9, duration), hook))
for s, e, txt in timeline:
    if s >= duration:
        continue
    start = max(0, s)
    end = min(duration, e)
    if end <= start:
        continue
    entries.append((start, end, txt))

dedup = []
seen = set()
for item in entries:
    key = (item[0], item[1], item[2])
    if key in seen:
        continue
    seen.add(key)
    dedup.append(item)

scene_dir.mkdir(parents=True, exist_ok=True)

def load_font(size: int):
    candidates = [
        "DejaVuSans.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    ]
    for cand in candidates:
        try:
            return ImageFont.truetype(cand, size=size)
        except Exception:
            pass
    return ImageFont.load_default()

font_title = load_font(54)
font_body = load_font(44)

def wrap_lines(draw, text, font, max_width):
    words = text.split()
    if not words:
        return [""]
    lines_out = []
    current = words[0]
    for word in words[1:]:
        probe = current + " " + word
        box = draw.textbbox((0, 0), probe, font=font)
        if (box[2] - box[0]) <= max_width:
            current = probe
        else:
            lines_out.append(current)
            current = word
    lines_out.append(current)
    return lines_out

def render_scene(path: Path, title_text: str, body_text: str):
    img = Image.new("RGB", (width, height), (18, 18, 18))
    draw = ImageDraw.Draw(img)
    margin_x = int(width * 0.08)
    max_w = width - (margin_x * 2)

    title_lines = wrap_lines(draw, title_text, font_title, max_w)
    body_lines = wrap_lines(draw, body_text, font_body, max_w)

    y = int(height * 0.18)
    for line in title_lines:
        box = draw.textbbox((0, 0), line, font=font_title)
        tw = box[2] - box[0]
        th = box[3] - box[1]
        draw.text(((width - tw) / 2, y), line, font=font_title, fill=(255, 255, 255))
        y += th + 10

    y += 40
    for line in body_lines:
        box = draw.textbbox((0, 0), line, font=font_body)
        tw = box[2] - box[0]
        th = box[3] - box[1]
        draw.text(((width - tw) / 2, y), line, font=font_body, fill=(210, 210, 210))
        y += th + 12

    img.save(path, format="PNG")

scene_files = []
for i, (s, e, txt) in enumerate(dedup):
    scene_path = scene_dir / f"scene_{i:03d}.png"
    render_scene(scene_path, title, txt)
    dur = max(0.5, float(e - s))
    scene_files.append((scene_path, dur))

if not scene_files:
    scene_path = scene_dir / "scene_000.png"
    render_scene(scene_path, title, hook)
    scene_files.append((scene_path, float(duration)))

with manifest_path.open("w", encoding="utf-8") as f:
    for path, dur in scene_files:
        f.write(f"{path}\t{dur:.3f}\n")

meta_path.write_text(
    f"source={input_md}\nidea_index={selected['idx']}\ntitle={title}\nhook={hook}\n",
    encoding="utf-8",
)
PY

: > "${FFMPEG_LOG}"
mkdir -p "${CLIP_DIR}"
: > "${CLIP_CONCAT}"
IMAGE_CONCAT="${TMP_DIR}/image_concat.txt"
: > "${IMAGE_CONCAT}"

idx=0
clip_failed=0
while IFS=$'\t' read -r scene_path scene_dur; do
  if [ -z "${scene_path:-}" ] || [ -z "${scene_dur:-}" ]; then
    continue
  fi
  esc_scene="${scene_path//\'/\'\\\'\'}"
  printf "file '%s'\n" "${esc_scene}" >> "${IMAGE_CONCAT}"
  printf "duration %s\n" "${scene_dur}" >> "${IMAGE_CONCAT}"
  clip_path="${CLIP_DIR}/clip_$(printf '%03d' "${idx}").mp4"
  if ! ffmpeg -y \
    -loop 1 -t "${scene_dur}" -i "${scene_path}" \
    -vf "zoompan=z='min(zoom+0.0012,1.12)':d=1:fps=${FPS}:s=${WIDTH}x${HEIGHT}" \
    -c:v libx264 \
    -preset "${VIDEO_PRESET}" \
    -crf "${VIDEO_CRF}" \
    -pix_fmt yuv420p \
    -an \
    "${clip_path}" >> "${FFMPEG_LOG}" 2>&1; then
    clip_failed=1
    break
  fi
  esc_clip="${clip_path//\'/\'\\\'\'}"
  printf "file '%s'\n" "${esc_clip}" >> "${CLIP_CONCAT}"
  idx=$((idx + 1))
done < "${SCENE_MANIFEST}"

if [ "${clip_failed}" -eq 0 ] && [ "${idx}" -gt 0 ]; then
  input_list="${CLIP_CONCAT}"
  animate_mode="on"
else
  # Fallback: keep deterministic output if zoom animation build fails.
  last_scene="$(tail -n 1 "${SCENE_MANIFEST}" | cut -f1)"
  if [ -n "${last_scene}" ]; then
    esc_last="${last_scene//\'/\'\\\'\'}"
    printf "file '%s'\n" "${esc_last}" >> "${IMAGE_CONCAT}"
  fi
  input_list="${IMAGE_CONCAT}"
  animate_mode="off"
fi

if ! ffmpeg -y \
  -f concat -safe 0 -i "${input_list}" \
  -f lavfi -i "anullsrc=channel_layout=stereo:sample_rate=48000" \
  -c:v libx264 \
  -preset "${VIDEO_PRESET}" \
  -crf "${VIDEO_CRF}" \
  -pix_fmt yuv420p \
  -c:a aac \
  -b:a 128k \
  -t "${DURATION}" \
  -shortest \
  -movflags +faststart \
  "${OUT_MP4}" >> "${FFMPEG_LOG}" 2>&1; then
  echo "[render_short_video_mp4] ffmpeg failed. log=${FFMPEG_LOG}"
  tail -n 40 "${FFMPEG_LOG}" || true
  exit 1
fi

rm -rf "${TMP_DIR}"
echo "[render_short_video_mp4] input=${INPUT_MD}"
echo "[render_short_video_mp4] output=${OUT_MP4}"
echo "[render_short_video_mp4] meta=${OUT_META}"
echo "[render_short_video_mp4] animate_mode=${animate_mode}"
