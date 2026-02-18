# Outputs (何を出すか)

## SNS outputs (default profile)
- `artifacts/sns/niche_reports/<stamp>.md`
  - 伸び率、平均視聴、競合数でスコア化したニッチ一覧
  - 根拠サンプル（投稿抜粋）

- `artifacts/sns/short_video_packs/<stamp>.md`
  - 1分ショート動画案（Hook / 秒別構成 / CTA）
  - Claude有効時はより具体化された企画案

- `artifacts/sns/videos/short_<stamp>.mp4`
  - short_video_pack から生成したアップロード用縦動画（H.264/AAC）

## 重要：出力が変わるポイント
- 何を自動化するかは「優先出力」で決まる
- 収集（OpenClaw）と状態管理（SQLite）を分離すると運用が安定する
