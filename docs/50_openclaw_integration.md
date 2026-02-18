# OpenClaw integration (SNS crawl runner)

This repository embeds OpenClaw as a runner for SNS crawling tasks.

## Integration model
- OpenClaw side:
  - crawl `x`, `youtube`, `tiktok`
  - write findings as JSONL to `ingest/inbox/`
- capsule side:
  - `step_ingest.sh` imports into SQLite (`events`)
  - `step_plan.sh` queues SNS jobs
  - `job_run.sh` generates niche reports and short-video packs

## Why this split
- OpenClaw feature changes do not break local state management
- SQLite remains the source of truth for idempotent operation
- You can swap collector implementations without changing pipeline core

## Embedded repo location
- `vendor/openclaw`
- Sync/update command: `bash bin/openclaw_sync.sh`

## Agent trigger helper
- `bash bin/openclaw_sns_agent.sh`
- This asks OpenClaw agent to gather SNS trends and write JSONL in the expected schema.

## Expected event schema
```json
{"source":"x","kind":"post","dedup_key":"x:tweet_id","payload":{"topic":"...","title":"...","description":"...","creator":"...","views":1234,"likes":120,"comments":21,"shares":12,"url":"...","ts_utc":"2026-02-18T12:00:00Z"}}
```

Only `x,youtube,tiktok` are ingested when `INGEST_ALLOWED_SOURCES` is configured.
