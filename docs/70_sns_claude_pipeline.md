# SNS Niche Crawl + Claude Short Video Pipeline

SNS向けの crawl -> ingest -> niche -> short-video 生成パイプラインです。

## What this pipeline does
- Ingest only `x`, `youtube`, `tiktok` events.
- Run hourly niche scan to detect high-growth / low-competition topics.
- Generate 1-minute short video idea packs every 2 hours.
- Optionally enrich idea quality with Claude (`ANTHROPIC_API_KEY`).

## 1) Prepare openclaw (embedded)
```bash
bash bin/openclaw_sync.sh
```

Then install/openclaw onboarding (one-time):
```bash
npm install -g openclaw@latest
openclaw onboard --install-daemon
```

## 2) Configure capsule
```bash
cp config/capsule.env.example config/capsule.env
```

Recommended values:
- `WORKLOAD_PROFILE="sns"`
- `SNS_SOURCES="x,youtube,tiktok"`
- `INGEST_ALLOWED_SOURCES="$SNS_SOURCES"`
- `ENABLE_CLAUDE_ENRICH="on"` (if Claude API key is available)
- `ANTHROPIC_API_KEY="..."`

## 3) Collect SNS data with openclaw
```bash
bash bin/openclaw_sns_agent.sh
```

The agent is asked to write JSONL into:
- `ingest/inbox/openclaw_sns_<timestamp>.jsonl`

JSONL line contract:
```json
{"source":"x","kind":"post","dedup_key":"x:tweet_id","payload":{"topic":"...","title":"...","description":"...","creator":"...","views":1234,"likes":120,"comments":21,"shares":12,"url":"...","ts_utc":"2026-02-18T12:00:00Z"}}
```

## 4) Run capsule cycle
```bash
bash bin/capsule_tick.sh
```

Outputs:
- Niche report: `artifacts/sns/niche_reports/*.md`
- 1-min short video pack: `artifacts/sns/short_video_packs/*.md`

## 5) Run only one job manually (optional)
```bash
bash bin/job_run.sh manual@sns_niche sns_niche_scan '{}'
bash bin/job_run.sh manual@sns_video sns_short_video_pack '{}'
```

## Notes
- `tool_ingest_file.py` enforces `INGEST_ALLOWED_SOURCES`.
- If Claude call fails, the short-video pack falls back to local heuristic generation.
- Keep auto-posting disabled. This pipeline is for analysis and draft generation only.
