# Failure modes (異常系) と対策

## 電源断/再起動
- jobs は lease で実行中を判定
- stale lease は `bin/sns_healthcheck.sh` で検知できる

## API詰まり/外部サービス停止
- ジョブは 3回までリトライ → 以降 blocked
- blocked は人間承認（状況判断）を要求するため、暴走しない

## スケジューラ停止/遅延
- `run/heartbeat.tick` の鮮度で検知
- `bin/sns_healthcheck.sh` で fail 判定可能

## ディスク逼迫
- `bin/sns_healthcheck.sh` を GitHub Actions で定期実行
- fail 時はメール通知（`/.github/workflows/sns-healthcheck.yml`）
