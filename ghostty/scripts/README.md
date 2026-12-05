# Ghostty Scripts

Ghostty のカスタムシェーダー `shaders/neon_clock_hq.glsl`（高品質版）および `shaders/neon_clock_lq.glsl`（低負荷・軽量版）に現在時刻をリアルタイム反映するためのスクリプト群です（macOS 向け）。

## スクリプト一覧

### `install-neon-clock-agent.sh`
`sync-neon-clock.sh` を毎分 0 秒に実行する macOS の LaunchAgent（`com.local.ghostty-neon-clock`）を登録・管理します。

- 実行ユーザーの環境に合わせて `~/Library/LaunchAgents/com.local.ghostty-neon-clock.plist` を生成
- 初回分の `sync-neon-clock.sh` を即実行して `neon_clock_hq_live.glsl` / `neon_clock_lq_live.glsl` を作成
- `launchctl` で LaunchAgent を登録・有効化（冪等に再実行可能）

```bash
# インストール・再登録
~/.config/ghostty/scripts/install-neon-clock-agent.sh

# アンインストール（LaunchAgent 停止＋plist 削除）
~/.config/ghostty/scripts/install-neon-clock-agent.sh --uninstall
```

### `sync-neon-clock.sh`
`shaders/neon_clock_hq.glsl` / `shaders/neon_clock_lq.glsl` をテンプレートとして、現在時刻（`CLOCK_LIVE_HOUR` / `CLOCK_LIVE_MIN`）を埋め込んだ `shaders/neon_clock_hq_live.glsl` / `shaders/neon_clock_lq_live.glsl` を生成します。

- `config.ghostty` で `neon_clock_*_live.glsl` が有効かつ Ghostty が起動中の場合、`SIGUSR2` を送ってシェーダーを再読み込み
- 通常は上記の LaunchAgent から毎分自動で呼ばれます（手動実行も可能）

```bash
~/.config/ghostty/scripts/sync-neon-clock.sh
```
