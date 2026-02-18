# SNS Niche Video Ops (Alpha)

SNS（X / YouTube / TikTok）をクロールし、
「伸びそうで競合が少ない」ニッチを抽出して、1分ショート動画案とMP4を作る運用リポジトリです。
openCraw をお試しで回しながら、実運用向けの動画化フローまで一気通貫で検証できます。

> このプロジェクトは **Alpha版** です。

## できること
- SNSニッチ探索（`sns_niche_scan`）
- 1分ショート動画企画生成（`sns_short_video_pack`）
- ローカル合成MP4生成（`bin/render_short_video_mp4.sh`）
- Sora APIでリアル寄り動画生成（`bin/sora_short_video.sh`）
- ヘルスチェック + GitHub Actions失敗通知

## リポジトリ名・ディレクトリ名変更の影響
- 現在は `CAPSULE_DIR` 未指定時に、各スクリプトが「実行中リポジトリのルート」を自動解決します。
- そのため、**ディレクトリ名やリポジトリ名を変えても動作に影響しにくい**構成です。
- 影響が出るのは、外部設定で絶対パスを固定している場合のみです（例: GitHub Variables の `CAPSULE_DIR`）。

## 前提環境
- bash
- curl
- jq
- sqlite3
- python3
- ffmpeg

推奨:
- Nix（マルチプラットフォーム共通化）

## セットアップ
### 1) Nix shell（推奨）
```bash
nix develop
```

`nix` が PATH に無い場合でも、`bin/*.sh` 実行時に既知パスのスキャン + `source` 復旧を試みます。

### 2) 設定ファイル作成
```bash
cp config/capsule.env.example config/capsule.env
```

### 3) OpenClawを配置
```bash
bash bin/openclaw_sync.sh
```

### 4) DB初期化
```bash
bash bin/db_init.sh
```

### 5) 1サイクル実行
```bash
bash bin/capsule_tick.sh
```

## APIキー取得先
- OpenAI API key（Sora用）:
  - https://platform.openai.com/api-keys
- Anthropic API key（Claude強化用）:
  - https://console.anthropic.com/settings/keys

## 必要な環境変数
`config/capsule.env` で主に以下を設定します。

必須（Soraを使う場合）:
- `OPENAI_API_KEY`

任意（Claude強化を使う場合）:
- `ENABLE_CLAUDE_ENRICH="on"`
- `ANTHROPIC_API_KEY`
- `CLAUDE_MODEL`（既定: `claude-sonnet-4-5`）

運用調整:
- `SNS_SOURCES="x,youtube,tiktok"`
- `TARGET_MARKET="jp"`
- `OUTPUT_LANGUAGE="ja"`
- `VIDEO_STYLE_PREF="real_video"`（`image_motion` も可）

## 実行コマンド
### SNSクロール実行
```bash
bash bin/openclaw_sns_agent.sh
```

### ニッチ抽出/企画生成（手動）
```bash
bash bin/job_run.sh manual@sns_niche sns_niche_scan '{}'
bash bin/job_run.sh manual@sns_video sns_short_video_pack '{}'
```

### ローカルMP4生成（アップロード用）
```bash
bash bin/render_short_video_mp4.sh
```

出力:
- `artifacts/sns/videos/short_<timestamp>.mp4`

### SoraでMP4生成
```bash
export OPENAI_API_KEY="sk-..."
bash bin/sora_short_video.sh
```

出力:
- `artifacts/sns/videos/sora_<timestamp>/short_sora_<timestamp>.mp4`
- `artifacts/sns/videos/sora_<timestamp>/meta.txt`

## コスト目安（Sora）
公式価格（参考）:
- `sora-2` 720x1280: `$0.10/秒`
- `sora-2-pro` 720x1280: `$0.30/秒`
- `sora-2-pro` 1024x1792: `$0.50/秒`

相場感（1本）:
- 既定（5シーン x 8秒 = 40秒）で `sora-2-pro` 720x1280 の場合、約 `$12.00`
- Claude併用で `$12.19` 程度は妥当レンジ
- `SORA_PARALLELISM` は速度にのみ影響（単価は不変）

簡易式:
- `概算USD = 生成秒数 x 単価(USD/秒) x SORA_TAKE_MULTIPLIER`

## 可変箇所（調整ポイント）
- 企画生成プロンプト:
  - `bin/tool_sns_ops.py` の `claude_short_video_pack()`
- Soraシーン生成プロンプト:
  - `bin/sora_short_video.sh` 内の Python heredoc（scene prompt組み立て）
- ニッチスコアロジック:
  - `bin/tool_sns_ops.py` の `score_topic()`

## ディレクトリ構成（最小）
```text
<repo>/
├── bin/
├── config/
├── docs/
├── ingest/
├── artifacts/
├── logs/
├── run/
├── state/
├── audit/
└── vendor/
```

## 監視（異常系特定）
```bash
bash bin/sns_healthcheck.sh
```

出力:
- `artifacts/health/sns_healthcheck_*.md`

## GitHub Actions（失敗時メール）
ワークフロー:
- `.github/workflows/sns-healthcheck.yml`

必要な設定:
- Repository Variables:
  - `CAPSULE_DIR`（未指定なら `GITHUB_WORKSPACE` を使用）
- Repository Secrets:
  - `SMTP_SERVER`
  - `SMTP_PORT`
  - `SMTP_USERNAME`
  - `SMTP_PASSWORD`
  - `ALERT_EMAIL_TO`
  - `ALERT_EMAIL_FROM`

## OSS公開前チェック
- `config/capsule.env` をコミットしない
- 実行ログ/生成物/DBをコミットしない（`.gitignore` 設定済み）
- APIキーは環境変数のみで管理する
