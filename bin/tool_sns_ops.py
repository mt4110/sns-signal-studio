#!/usr/bin/env python3
"""SNS niche analysis and short-video plan generator for capsule."""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import sqlite3
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

WORD_RE = re.compile(r"[A-Za-z][A-Za-z0-9_]{2,}|[ぁ-んァ-ン一-龯]{2,}")
HASH_RE = re.compile(r"[#＃]([A-Za-z0-9_ぁ-んァ-ン一-龯]{2,})")

STOPWORDS = {
    "the",
    "and",
    "for",
    "with",
    "that",
    "this",
    "from",
    "your",
    "you",
    "are",
    "was",
    "were",
    "have",
    "has",
    "had",
    "not",
    "but",
    "into",
    "about",
    "will",
    "can",
    "just",
    "new",
    "how",
    "what",
    "when",
    "where",
    "why",
    "who",
    "https",
    "http",
    "com",
    "www",
    "shorts",
    "tiktok",
    "youtube",
    "twitter",
    "video",
    "動画",
    "今日",
    "明日",
    "これ",
    "それ",
    "ため",
    "する",
    "した",
    "して",
    "です",
    "ます",
    "こと",
    "よう",
    "ある",
    "いる",
    "なる",
    "れる",
    "さん",
}

MARKET_PLATFORM_WEIGHTS: dict[str, dict[str, float]] = {
    "jp": {"tiktok": 0.45, "youtube": 0.4, "x": 0.15},
    "global": {"tiktok": 0.45, "youtube": 0.4, "x": 0.15},
}

STYLE_PRIORS: dict[str, dict[str, dict[str, float]]] = {
    "image_motion": {
        "tiktok": {"stop": 0.038, "completion": 0.26, "engagement": 0.03},
        "youtube": {"stop": 0.031, "completion": 0.30, "engagement": 0.024},
        "x": {"stop": 0.025, "completion": 0.23, "engagement": 0.017},
    },
    "real_video": {
        "tiktok": {"stop": 0.050, "completion": 0.33, "engagement": 0.038},
        "youtube": {"stop": 0.040, "completion": 0.37, "engagement": 0.029},
        "x": {"stop": 0.030, "completion": 0.28, "engagement": 0.020},
    },
}


@dataclass
class TopicStats:
    topic: str
    mentions: int = 0
    mentions_recent: int = 0
    mentions_prev: int = 0
    views_sum: float = 0.0
    engagement_sum: float = 0.0
    creators: set[str] = field(default_factory=set)
    sources: set[str] = field(default_factory=set)
    examples: list[dict[str, Any]] = field(default_factory=list)


@dataclass
class EventItem:
    ts: datetime
    source: str
    kind: str
    payload: dict[str, Any]


def parse_utc(ts: str) -> datetime:
    text = (ts or "").strip()
    if not text:
        return datetime.now(timezone.utc)
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        return datetime.fromisoformat(text).astimezone(timezone.utc)
    except ValueError:
        return datetime.now(timezone.utc)


def to_float(value: Any, default: float = 0.0) -> float:
    if value is None:
        return default
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, str):
        v = value.strip().lower().replace(",", "")
        mul = 1.0
        if v.endswith("k"):
            mul = 1_000.0
            v = v[:-1]
        elif v.endswith("m"):
            mul = 1_000_000.0
            v = v[:-1]
        try:
            return float(v) * mul
        except ValueError:
            return default
    return default


def pick_first(payload: dict[str, Any], keys: list[str]) -> Any:
    for key in keys:
        if key in payload and payload[key] not in (None, ""):
            return payload[key]
    return None


def extract_text(payload: dict[str, Any]) -> str:
    parts: list[str] = []
    for key in (
        "title",
        "text",
        "content",
        "description",
        "caption",
        "summary",
        "transcript",
        "snippet",
    ):
        value = payload.get(key)
        if isinstance(value, str):
            parts.append(value)
    tags = payload.get("hashtags")
    if isinstance(tags, list):
        parts.extend(str(x) for x in tags)
    elif isinstance(tags, str):
        parts.append(tags)
    return "\n".join(parts)


def normalize_token(token: str) -> str:
    t = token.lower().strip(" _-\t\n\r")
    if len(t) < 2:
        return ""
    if t in STOPWORDS:
        return ""
    if re.fullmatch(r"\d+", t):
        return ""
    return t


def extract_topics(payload: dict[str, Any]) -> set[str]:
    topics: set[str] = set()
    text = extract_text(payload)
    for raw in HASH_RE.findall(text):
        t = normalize_token(raw)
        if t:
            topics.add(t)
    explicit_topic = payload.get("topic") or payload.get("niche")
    if isinstance(explicit_topic, str):
        t = normalize_token(explicit_topic)
        if t:
            topics.add(t)
    for raw in WORD_RE.findall(text):
        t = normalize_token(raw)
        if t:
            topics.add(t)
    return topics


def extract_creator(payload: dict[str, Any]) -> str:
    creator = pick_first(
        payload,
        [
            "creator_id",
            "creator",
            "author_id",
            "author",
            "channel_id",
            "channel",
            "username",
            "user",
        ],
    )
    if isinstance(creator, dict):
        creator = creator.get("id") or creator.get("name")
    return str(creator).strip().lower() if creator else "unknown"


def extract_views(payload: dict[str, Any]) -> float:
    return to_float(
        pick_first(
            payload,
            [
                "views",
                "view_count",
                "plays",
                "play_count",
                "impressions",
            ],
        )
    )


def extract_engagement(payload: dict[str, Any]) -> float:
    likes = to_float(pick_first(payload, ["likes", "like_count", "favorite_count"]))
    comments = to_float(pick_first(payload, ["comments", "comment_count", "reply_count"]))
    shares = to_float(pick_first(payload, ["shares", "share_count", "retweets", "repost_count"]))
    saves = to_float(pick_first(payload, ["saves", "save_count", "bookmarks", "bookmark_count"]))
    return likes + (comments * 2.0) + (shares * 3.0) + (saves * 1.5)


def load_events(db_path: Path, sources: set[str], lookback_hours: int) -> list[EventItem]:
    con = sqlite3.connect(str(db_path))
    cur = con.cursor()
    ts_from = (datetime.now(timezone.utc) - timedelta(hours=lookback_hours)).strftime("%Y-%m-%dT%H:%M:%SZ")
    query = "SELECT ts_utc, source, kind, payload_json FROM events WHERE ts_utc >= ? ORDER BY ts_utc DESC"
    rows = cur.execute(query, (ts_from,)).fetchall()
    con.close()

    items: list[EventItem] = []
    for ts_utc, source, kind, payload_json in rows:
        src = str(source).strip().lower()
        if sources and src not in sources:
            continue
        try:
            payload = json.loads(payload_json)
            if not isinstance(payload, dict):
                payload = {"payload": payload}
        except json.JSONDecodeError:
            payload = {"raw": str(payload_json)}
        items.append(EventItem(ts=parse_utc(str(ts_utc)), source=src, kind=str(kind), payload=payload))
    return items


def score_topic(stats: TopicStats) -> float:
    avg_views = stats.views_sum / max(stats.mentions, 1)
    eng_rate = stats.engagement_sum / max(stats.views_sum, 1.0)
    creators = max(len(stats.creators), 1)
    growth = (stats.mentions_recent - stats.mentions_prev) / max(stats.mentions_prev, 1)
    novelty_proxy = max(min(growth, 2.5), -0.5) * (1.0 / max(math.log1p(creators), 0.7))
    if stats.mentions <= 8:
        novelty_proxy += 0.25

    score = 0.0
    score += math.log1p(stats.mentions) * 1.5
    score += math.log1p(max(avg_views, 0.0)) * 1.2
    score += min(eng_rate * 120.0, 3.5)
    score += max(min(growth, 3.0), -1.0) * 1.8
    score += novelty_proxy * 2.0
    score -= math.log1p(max(creators - 1, 0)) * 0.9
    if creators <= 3:
        score += 1.2
    return score


def aggregate_topics(
    events: list[EventItem],
    min_events: int,
    top_n: int,
) -> list[dict[str, Any]]:
    now = datetime.now(timezone.utc)
    recent_from = now - timedelta(hours=24)
    prev_from = now - timedelta(hours=48)

    table: dict[str, TopicStats] = {}
    for ev in events:
        topics = extract_topics(ev.payload)
        if not topics:
            continue
        views = extract_views(ev.payload)
        engagement = extract_engagement(ev.payload)
        creator = extract_creator(ev.payload)
        sample_text = extract_text(ev.payload).replace("\n", " ").strip()

        for topic in topics:
            st = table.get(topic)
            if st is None:
                st = TopicStats(topic=topic)
                table[topic] = st
            st.mentions += 1
            st.views_sum += views
            st.engagement_sum += engagement
            st.creators.add(creator)
            st.sources.add(ev.source)
            if ev.ts >= recent_from:
                st.mentions_recent += 1
            elif ev.ts >= prev_from:
                st.mentions_prev += 1
            if len(st.examples) < 3:
                st.examples.append(
                    {
                        "source": ev.source,
                        "kind": ev.kind,
                        "views": round(views),
                        "engagement": round(engagement),
                        "snippet": sample_text[:120],
                    }
                )

    rows: list[dict[str, Any]] = []
    for topic, st in table.items():
        if st.mentions < min_events:
            continue
        avg_views = st.views_sum / max(st.mentions, 1)
        eng_rate = st.engagement_sum / max(st.views_sum, 1.0)
        growth = (st.mentions_recent - st.mentions_prev) / max(st.mentions_prev, 1)
        score = score_topic(st)
        rows.append(
            {
                "topic": topic,
                "score": round(score, 3),
                "mentions": st.mentions,
                "mentions_recent": st.mentions_recent,
                "mentions_prev": st.mentions_prev,
                "growth": round(growth, 3),
                "avg_views": round(avg_views, 2),
                "eng_rate": round(eng_rate, 4),
                "competition_creators": len(st.creators),
                "sources": sorted(st.sources),
                "examples": st.examples,
            }
        )

    rows.sort(key=lambda x: (x["score"], x["mentions"], x["avg_views"]), reverse=True)
    return rows[:top_n]


def markdown_niche_report(rows: list[dict[str, Any]], total_events: int, sources: set[str], lookback_hours: int) -> str:
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    lines = [
        f"# SNS Niche Opportunity Report ({now})",
        "",
        "## Scope",
        f"- Sources: {', '.join(sorted(sources)) if sources else 'all'}",
        f"- Lookback: {lookback_hours}h",
        f"- Events analyzed: {total_events}",
        f"- Niches selected: {len(rows)}",
        "",
    ]

    if not rows:
        lines.extend(
            [
                "## Result",
                "No niche passed the minimum threshold. Increase lookback or lower `SNS_MIN_EVENTS_PER_TOPIC`.",
            ]
        )
        return "\n".join(lines)

    lines.extend(
        [
            "## Ranked Niches",
            "| Topic | Score | Mentions | Growth24h | Avg Views | Competition | Sources |",
            "|---|---:|---:|---:|---:|---:|---|",
        ]
    )
    for row in rows:
        growth_pct = f"{row['growth'] * 100:.1f}%"
        lines.append(
            f"| {row['topic']} | {row['score']:.2f} | {row['mentions']} | {growth_pct} | "
            f"{row['avg_views']:.0f} | {row['competition_creators']} | {', '.join(row['sources'])} |"
        )

    lines.append("")
    lines.append("## Evidence Samples")
    for row in rows[:8]:
        lines.append(f"### {row['topic']}")
        lines.append(
            "- Why now: "
            f"mentions={row['mentions']} / growth24h={row['growth'] * 100:.1f}% / "
            f"competition={row['competition_creators']} creators"
        )
        for ex in row["examples"]:
            snippet = ex["snippet"] or "(no text)"
            lines.append(
                f"- [{ex['source']}/{ex['kind']}] views={ex['views']} eng={ex['engagement']} :: {snippet}"
            )
        lines.append("")

    lines.append("## Next Action")
    lines.append("Use the top 3-5 niches for the next 1-minute short video ideation batch.")
    return "\n".join(lines)


def _niche_strength(rows: list[dict[str, Any]]) -> float:
    if not rows:
        return 1.0
    top = rows[:10]
    score_avg = sum(float(r.get("score", 0.0)) for r in top) / max(len(top), 1)
    growth_avg = sum(float(r.get("growth", 0.0)) for r in top) / max(len(top), 1)
    views_avg = sum(float(r.get("avg_views", 0.0)) for r in top) / max(len(top), 1)
    competition_avg = sum(float(r.get("competition_creators", 1)) for r in top) / max(len(top), 1)

    growth_factor = max(0.6, min(1.7, 1.0 + growth_avg * 0.45))
    score_factor = max(0.7, min(1.5, 0.95 + score_avg / 18.0))
    views_factor = max(0.7, min(1.4, 0.9 + math.log1p(views_avg) / 25.0))
    competition_factor = max(0.65, min(1.25, 1.18 - math.log1p(max(competition_avg - 1.0, 0.0)) / 6.0))
    return growth_factor * score_factor * views_factor * competition_factor


def estimate_style_scores(rows: list[dict[str, Any]], market: str) -> dict[str, Any]:
    market_key = (market or "jp").strip().lower()
    weights = MARKET_PLATFORM_WEIGHTS.get(market_key, MARKET_PLATFORM_WEIGHTS["global"])
    niche_factor = _niche_strength(rows)
    baseline_impressions = 10_000.0

    results: dict[str, Any] = {}
    for style, priors in STYLE_PRIORS.items():
        total_expected = 0.0
        platform_breakdown: dict[str, float] = {}
        for platform, w in weights.items():
            p = priors.get(platform) or priors["tiktok"]
            expected = baseline_impressions * p["stop"] * p["completion"] * (1.0 + (p["engagement"] * 5.0)) * niche_factor
            expected *= w
            platform_breakdown[platform] = expected
            total_expected += expected
        results[style] = {
            "expected_views_index": round(total_expected, 1),
            "platform_breakdown": {k: round(v, 1) for k, v in platform_breakdown.items()},
        }

    return {
        "market": market_key,
        "niche_factor": round(niche_factor, 3),
        "styles": results,
    }


def markdown_strategy_section(rows: list[dict[str, Any]], market: str, language: str) -> str:
    estimates = estimate_style_scores(rows, market)
    styles = estimates["styles"]
    image_score = float(styles["image_motion"]["expected_views_index"])
    real_score = float(styles["real_video"]["expected_views_index"])
    winner = "real_video" if real_score >= image_score else "image_motion"
    diff_pct = 0.0
    if image_score > 0:
        diff_pct = ((real_score - image_score) / image_score) * 100.0

    if language.strip().lower().startswith("ja"):
        lines = [
            "## フォーマットA/B定量比較（推定）",
            f"- Market: {estimates['market']} / NicheFactor: {estimates['niche_factor']}",
            "- 指標: `expected_views_index`（3秒停止率×完視聴率×エンゲージ率を基にした相対指標）",
            "",
            "| Style | Expected Views Index | TikTok | YouTube | X |",
            "|---|---:|---:|---:|---:|",
            f"| image_motion | {styles['image_motion']['expected_views_index']} | "
            f"{styles['image_motion']['platform_breakdown'].get('tiktok', 0)} | "
            f"{styles['image_motion']['platform_breakdown'].get('youtube', 0)} | "
            f"{styles['image_motion']['platform_breakdown'].get('x', 0)} |",
            f"| real_video | {styles['real_video']['expected_views_index']} | "
            f"{styles['real_video']['platform_breakdown'].get('tiktok', 0)} | "
            f"{styles['real_video']['platform_breakdown'].get('youtube', 0)} | "
            f"{styles['real_video']['platform_breakdown'].get('x', 0)} |",
            "",
            f"- 推奨: `{winner}`（real_video は image_motion 比 {diff_pct:.1f}%）",
            "- 低コスト運用: image_motion で毎日3本、勝ち筋のみ real_video 化",
            "",
        ]
    else:
        lines = [
            "## Quantitative Format A/B Estimate",
            f"- Market: {estimates['market']} / NicheFactor: {estimates['niche_factor']}",
            "- Metric: `expected_views_index` (relative, not guaranteed absolute views)",
            "",
            "| Style | Expected Views Index | TikTok | YouTube | X |",
            "|---|---:|---:|---:|---:|",
            f"| image_motion | {styles['image_motion']['expected_views_index']} | "
            f"{styles['image_motion']['platform_breakdown'].get('tiktok', 0)} | "
            f"{styles['image_motion']['platform_breakdown'].get('youtube', 0)} | "
            f"{styles['image_motion']['platform_breakdown'].get('x', 0)} |",
            f"| real_video | {styles['real_video']['expected_views_index']} | "
            f"{styles['real_video']['platform_breakdown'].get('tiktok', 0)} | "
            f"{styles['real_video']['platform_breakdown'].get('youtube', 0)} | "
            f"{styles['real_video']['platform_breakdown'].get('x', 0)} |",
            "",
            f"- Recommendation: `{winner}` (real_video vs image_motion: {diff_pct:.1f}%)",
            "",
        ]
    return "\n".join(lines)


def heuristic_short_video_pack(
    rows: list[dict[str, Any]],
    idea_count: int,
    language: str,
    market: str,
    video_style_pref: str,
) -> str:
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    is_ja = language.strip().lower().startswith("ja")
    if is_ja:
        lines = [
            f"# 1分ショート動画アイデア ({now})",
            "",
            "ローカル推定で生成（Claude未使用）。",
            f"- market: {market}",
            f"- preferred_style: {video_style_pref}",
            "",
        ]
    else:
        lines = [
            f"# 1-Minute Short Video Ideas ({now})",
            "",
            "Generated by local heuristic (Claude not used).",
            f"- market: {market}",
            f"- preferred_style: {video_style_pref}",
            "",
        ]

    if not rows:
        lines.append("No niche data available. Run `sns_niche_scan` first.")
        return "\n".join(lines)

    if idea_count <= 0:
        idea_count = 1

    if is_ja:
        angle_pack = [
            ("失敗回避", "9割が見落とすポイント"),
            ("初心者導線", "24時間で始めるならこれ"),
            ("3ステップ", "この3ステップで再現"),
            ("比較検証", "定番より伸びる理由"),
            ("事例分解", "この投稿が伸びた理由"),
        ]
    else:
        angle_pack = [
            ("mistake fix", "Most creators miss this"),
            ("beginner setup", "Start this niche in 24 hours"),
            ("3-step framework", "Use this 3-step script"),
            ("comparison", "This beats the common method"),
            ("case breakdown", "Why this post got traction"),
        ]

    for i in range(idea_count):
        topic = rows[i % len(rows)]["topic"]
        angle, hook_prefix = angle_pack[i % len(angle_pack)]
        if is_ja:
            lines.append(f"## 企画 {i + 1}: {topic}")
            lines.append(f"- 角度: {angle}")
            lines.append(f"- Hook (0-5秒): 「{hook_prefix}。{topic}で解説」")
            lines.append("- Scene 1 (5-20秒): トレンド背景と数値シグナルを1つ提示")
            lines.append("- Scene 2 (20-45秒): そのまま使えるテンプレを提示")
            lines.append("- Scene 3 (45-55秒): ミニ実績または事例を提示")
            lines.append("- CTA (55-60秒): 保存・フォロー・コメント誘導")
            lines.append("- 推奨: 9:16 / 日本語字幕 / 130-150wpm / フォントに軽い拡大アニメ")
        else:
            lines.append(f"## Idea {i + 1}: {topic}")
            lines.append(f"- Angle: {angle}")
            lines.append(f"- Hook (0-5s): \"{hook_prefix} in {topic}.\"")
            lines.append("- Scene 1 (5-20s): Show trend context + one quantitative signal.")
            lines.append("- Scene 2 (20-45s): Give a reproducible script/template viewers can copy.")
            lines.append("- Scene 3 (45-55s): Show proof or mini result from one creator example.")
            lines.append("- CTA (55-60s): Ask viewers to comment their niche for next breakdown.")
            lines.append("- Recommended format: vertical 9:16, subtitles on, 130-150 wpm narration.")
        lines.append("")

    lines.append(markdown_strategy_section(rows, market=market, language=language))
    return "\n".join(lines)


def claude_short_video_pack(
    rows: list[dict[str, Any]],
    idea_count: int,
    model: str,
    api_key: str,
    language: str,
    market: str,
    video_style_pref: str,
) -> str | None:
    if not api_key:
        return None

    focus_rows = rows[:12]
    payload = {
        "model": model,
        "max_tokens": 2200,
        "temperature": 0.7,
        "messages": [
            {
                "role": "user",
                "content": [
                    {
                        "type": "text",
                        # Tuning point for OSS users:
                        # adjust hook rules, KPI focus, and uniqueness constraints here.
                        "text": (
                            f"あなたはショート動画ストラテジストです。市場={market}、出力言語={language}。"
                            f"60秒動画の企画を必ず {idea_count} 本作成してください。"
                            "重要: 再生数最大化のため、既存の焼き直しを避け、ユニーク性を最優先すること。"
                            "特に以下を守る:\n"
                            "- 既存の一般論ではなく、視聴者が見慣れていない切り口を作る\n"
                            "- Hook は先に結論/意外性を置く（12語以内）\n"
                            "- 0-5秒でパターン破壊（視覚差分・強い数字・逆説）\n"
                            "- フォントに軽いアニメ（拡大/バウンス）を入れる前提でテロップ文を短く設計\n"
                            f"- 推奨動画スタイルは {video_style_pref}\n\n"
                            "各企画に必須の項目:\n"
                            "title, target audience, hook, script timeline(0-5/5-20/20-45/45-55/55-60), "
                            "shot list(3 bullets), CTA, uniqueness rationale(なぜ競合と差別化できるか), "
                            "A/B(KPI想定: 3秒維持率, 完視聴率, 保存率)。\n"
                            "Markdownのみで返答。\n\n"
                            f"Niche JSON:\n{json.dumps(focus_rows, ensure_ascii=False, indent=2)}"
                        ),
                    }
                ],
            }
        ],
    }

    req = urllib.request.Request(
        "https://api.anthropic.com/v1/messages",
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "content-type": "application/json",
            "x-api-key": api_key,
            "anthropic-version": "2023-06-01",
        },
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=45) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as err:
        detail = err.read().decode("utf-8", errors="replace")[:300]
        return f"Claude request failed: HTTP {err.code} {detail}"
    except Exception as err:  # noqa: BLE001
        return f"Claude request failed: {err}"

    blocks = data.get("content", [])
    texts = [str(b.get("text", "")).strip() for b in blocks if b.get("type") == "text"]
    merged = "\n\n".join(t for t in texts if t)
    return merged or "Claude returned an empty response."


def write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text.rstrip() + "\n", encoding="utf-8")


def command_niche_scan(args: argparse.Namespace) -> int:
    db_path = Path(args.db)
    out_path = Path(args.out)
    sources = {s.strip().lower() for s in args.sources.split(",") if s.strip()}

    events = load_events(db_path, sources, args.lookback_hours)
    rows = aggregate_topics(events, min_events=args.min_events, top_n=args.top_n)
    report = markdown_niche_report(rows, total_events=len(events), sources=sources, lookback_hours=args.lookback_hours)
    write_text(out_path, report)

    print(
        f"[tool_sns_ops] mode=niche_scan events={len(events)} niches={len(rows)} out={out_path}"
    )
    return 0


def command_short_video(args: argparse.Namespace) -> int:
    db_path = Path(args.db)
    out_path = Path(args.out)
    sources = {s.strip().lower() for s in args.sources.split(",") if s.strip()}

    events = load_events(db_path, sources, args.lookback_hours)
    rows = aggregate_topics(events, min_events=args.min_events, top_n=max(args.idea_count, 12))

    use_claude = str(args.enable_claude).strip().lower() in {"on", "true", "1", "yes"}
    model = args.claude_model.strip() or "claude-sonnet-4-5"
    language = (args.language or "ja").strip().lower()
    market = (args.market or "jp").strip().lower()
    video_style_pref = (args.video_style or "real_video").strip().lower()
    api_key = os.getenv("ANTHROPIC_API_KEY", "").strip()

    if use_claude:
        result = claude_short_video_pack(
            rows,
            args.idea_count,
            model=model,
            api_key=api_key,
            language=language,
            market=market,
            video_style_pref=video_style_pref,
        )
        if result and not result.startswith("Claude request failed"):
            if language.startswith("ja"):
                text = "# 1分ショート動画アイデア（Claude）\n\n" + result
            else:
                text = "# 1-Minute Short Video Ideas (Claude)\n\n" + result
            text += "\n\n" + markdown_strategy_section(rows, market=market, language=language)
        else:
            fallback = heuristic_short_video_pack(
                rows,
                args.idea_count,
                language=language,
                market=market,
                video_style_pref=video_style_pref,
            )
            text = fallback + "\n\n" + (result or "Claude request failed.")
    else:
        text = heuristic_short_video_pack(
            rows,
            args.idea_count,
            language=language,
            market=market,
            video_style_pref=video_style_pref,
        )

    write_text(out_path, text)
    print(
        f"[tool_sns_ops] mode=short_video events={len(events)} niches={len(rows)} "
        f"claude={use_claude} out={out_path}"
    )
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="SNS niche and short-video operations")
    sub = parser.add_subparsers(dest="command", required=True)

    p_niche = sub.add_parser("niche-scan", help="Generate niche opportunity report")
    p_niche.add_argument("--db", required=True, help="Path to capsule sqlite DB")
    p_niche.add_argument("--out", required=True, help="Output markdown path")
    p_niche.add_argument("--sources", default="x,youtube,tiktok", help="Comma-separated sources")
    p_niche.add_argument("--lookback-hours", type=int, default=72, help="Lookback window in hours")
    p_niche.add_argument("--min-events", type=int, default=3, help="Minimum events per niche")
    p_niche.add_argument("--top-n", type=int, default=20, help="Top niches to keep")
    p_niche.set_defaults(func=command_niche_scan)

    p_video = sub.add_parser("short-video", help="Generate 1-minute short-video pack")
    p_video.add_argument("--db", required=True, help="Path to capsule sqlite DB")
    p_video.add_argument("--out", required=True, help="Output markdown path")
    p_video.add_argument("--sources", default="x,youtube,tiktok", help="Comma-separated sources")
    p_video.add_argument("--lookback-hours", type=int, default=72, help="Lookback window in hours")
    p_video.add_argument("--min-events", type=int, default=3, help="Minimum events per niche")
    p_video.add_argument("--idea-count", type=int, default=8, help="Number of short-video ideas")
    p_video.add_argument(
        "--enable-claude",
        default="off",
        help="Enable Claude enrichment (on/off). Requires ANTHROPIC_API_KEY in env.",
    )
    p_video.add_argument(
        "--claude-model",
        default="claude-sonnet-4-5",
        help="Claude model name (e.g. claude-sonnet-4-5)",
    )
    p_video.add_argument("--language", default="ja", help="Output language (ja/en)")
    p_video.add_argument("--market", default="jp", help="Target market (jp/global)")
    p_video.add_argument(
        "--video-style",
        default="real_video",
        help="Preferred style hint (real_video/image_motion/hybrid)",
    )
    p_video.set_defaults(func=command_short_video)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
