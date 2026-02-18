# Architecture (capsule)

## Roles (責務の分離)
- Human (まーきー): 仕様/優先順位/最終承認（人間の王座）
- Design (そらちゃそ): 設計の言語化、停止条件、評価軸、タスク分割品質
- Labor (あんびちゃそ等): 実装/反復/検証（肉体）
- Runner/Trigger: OpenClaw など外部実行器（差し替え可能）
- Process Nervous System: capsule (このrepo) — **状態 + 監査 + 冪等実行 + 再実行**

## Data flow (ざっくり)
1) 外部（OpenClaw/手動/他自動化）が `ingest/inbox/*.jsonl` にイベント投下  
2) `step_ingest.sh` が SQLite の `events` に取り込み（dedup_keyで冪等）  
3) `step_plan.sh` が **実行すべきジョブ** を `jobs` に生成（時間バケットで冪等）  
4) `step_act.sh` が lease を取って実行（失敗は backoff で再実行、3回でblocked）  
5) 生成物は `artifacts/` に出す（常に“下書き/パック”まで）  
6) `outputs` と `audit/audit.tsv` に記録（追記＋ハッシュ連鎖）

## Why this beats “ただの自動化”
- 自動化=手を動かすだけだと、事故る（いつ/何を/なぜ出したかが追えない）
- capsuleは **状態（State）** を作って、AIが「先回り」できる足場を作る
- 破綻しない条件：冪等 / 監査 / キルスイッチ / human approval / 再実行戦略
