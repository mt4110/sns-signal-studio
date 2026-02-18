# Security & Ops Hardening

## 権限分離（最低ライン）
- capsule は **一般ユーザー** で動かす（rootで回さない）
- トークン類（Discord webhook / GitHub token / OpenClaw creds）は
  - `config/capsule.env` に置く（git管理しない）
  - 可能なら Keychain / 1Password CLI 等へ移し替える（将来拡張）

## ストレージ設計
- `state/capsule.sqlite` が正本（WAL）
- `artifacts/` は再生成可能（ただし監査用に残す）
- `audit/audit.tsv` は追記オンリー（改ざん検知のためのハッシュ連鎖）
- バックアップは外部仕組み（Time Machine / スナップショット / rsync）で運用

## 出力設計（安全柵）
- デフォルトは **HUMAN_APPROVAL=on**
- capsule は「送信/投稿/マージ」をしない（危険なので）
- 生成物は *下書き/候補* として通知するだけ

## 監査ログ（改ざん耐性）
`audit/audit.tsv` は各行に `prev_hash` と `line_hash` を持つ：
- 過去行を改変すると、後続すべての `prev_hash` と矛盾する
- ログが“鎖”になっているので、改ざんが目立つ
