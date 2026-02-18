#!/usr/bin/env python3
import hashlib
import json
import argparse
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

def sha256_text(s: str) -> str:
    return hashlib.sha256(s.encode("utf-8")).hexdigest()

def now_utc_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def normalize_line(raw: str):
    raw = raw.strip()
    if not raw:
        return None
    obj = json.loads(raw)
    source = str(obj.get("source", "unknown"))
    kind = str(obj.get("kind", "unknown"))
    dedup_key = str(obj.get("dedup_key", "")).strip()
    payload = obj.get("payload", obj)
    payload_json = json.dumps(payload, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    if not dedup_key:
        dedup_key = sha256_text(f"{source}|{kind}|{payload_json}")
    ts_utc = str(obj.get("ts_utc", "")).strip() or now_utc_iso()
    return (ts_utc, source, kind, dedup_key, payload_json)

def parse_args():
    parser = argparse.ArgumentParser(description="Ingest JSON/JSONL events into capsule DB.")
    parser.add_argument("db_path", help="SQLite DB path")
    parser.add_argument("file_path", help="Input JSON/JSONL file")
    parser.add_argument(
        "--allowed-sources",
        default="",
        help="Comma-separated allowlist for event source. Empty means accept all.",
    )
    return parser.parse_args()


def main():
    args = parse_args()
    db_path = Path(args.db_path)
    path = Path(args.file_path)
    allowed_sources = {
        s.strip().lower()
        for s in args.allowed_sources.split(",")
        if s.strip()
    }
    con = sqlite3.connect(str(db_path))
    con.execute("PRAGMA journal_mode=WAL;")
    con.execute("PRAGMA synchronous=NORMAL;")
    cur = con.cursor()

    inserted = 0
    skipped = 0
    skipped_source = 0

    # Support .json as single object or array
    if path.suffix == ".json":
        data = json.loads(path.read_text(encoding="utf-8"))
        lines = []
        if isinstance(data, list):
            lines = [json.dumps(x, ensure_ascii=False) for x in data]
        else:
            lines = [json.dumps(data, ensure_ascii=False)]
    else:
        lines = path.read_text(encoding="utf-8").splitlines()

    for raw in lines:
        item = normalize_line(raw)
        if not item:
            continue
        source = str(item[1]).strip().lower()
        if allowed_sources and source not in allowed_sources:
            skipped_source += 1
            continue
        try:
            cur.execute(
                "INSERT INTO events (ts_utc, source, kind, dedup_key, payload_json) VALUES (?,?,?,?,?)",
                item,
            )
            inserted += 1
        except sqlite3.IntegrityError:
            skipped += 1

    con.commit()
    con.close()
    print(
        "[tool_ingest_file] "
        f"inserted={inserted} skipped={skipped} skipped_source={skipped_source} file={path.name}"
    )

if __name__ == "__main__":
    main()
