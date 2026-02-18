-- capsule state schema (SQLite)
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;

CREATE TABLE IF NOT EXISTS events (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  ts_utc        TEXT NOT NULL,
  source        TEXT NOT NULL,
  kind          TEXT NOT NULL,
  dedup_key     TEXT NOT NULL UNIQUE,
  payload_json  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS jobs (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  job_key         TEXT NOT NULL UNIQUE,
  kind            TEXT NOT NULL,
  status          TEXT NOT NULL, -- queued/running/succeeded/failed/blocked
  attempt         INTEGER NOT NULL DEFAULT 0,
  next_run_utc    TEXT NOT NULL,
  started_utc     TEXT,
  finished_utc    TEXT,
  last_error      TEXT,
  lease_until_utc TEXT,
  payload_json    TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS outputs (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  ts_utc          TEXT NOT NULL,
  output_kind     TEXT NOT NULL,
  artifact_path   TEXT NOT NULL,
  sha256          TEXT NOT NULL,
  related_job_key TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS health (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

-- indices
CREATE INDEX IF NOT EXISTS idx_events_ts ON events(ts_utc);
CREATE INDEX IF NOT EXISTS idx_jobs_status_next ON jobs(status, next_run_utc);
