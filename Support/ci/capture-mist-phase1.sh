#!/usr/bin/env bash
# 雾光 Phase 1 截图：iPhone 16 Pro（402×874pt）今天 / 全屏黑胶 / 跨页迷你条，浅色 + 深色。
# 用法：Support/ci/capture-mist-phase1.sh <GameMate.app 路径> [模拟器 UDID]
# 说明：-seedMistDemo / -seedMusicDemo 只在截图流程生效，写入/展示演示简报与曲目状态，不改变正常启动。
set -euo pipefail

APP="${1:?用法: $0 <GameMate.app> [UDID]}"
UDID="${2:-}"

if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl list devices available | grep -E "^ +iPhone 16 Pro \(" | head -1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' || true)
fi
if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl list devices available | grep -E "^ +iPhone" | head -1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' || true)
fi
if [ -z "$UDID" ]; then
  echo "没有可用的 iOS 模拟器"
  xcrun simctl list devices available
  exit 1
fi
test -d "$APP"

OUT="DesignSnapshots/mist-phase1"
mkdir -p "$OUT"

xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"

# 预热一次，避免第一张拍到白色启动屏
xcrun simctl launch "$UDID" com.example.gamemate -startTab home -appearance light -seedMistDemo -seedMusicDemo >/dev/null || true
sleep 25
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true

shot() {   # $1 = 启动参数, $2 = 文件名（不含后缀）
  xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
  xcrun simctl launch "$UDID" com.example.gamemate -AppleLanguages "(zh-Hans)" -AppleLocale zh_CN $1 >/dev/null
  sleep 20
  xcrun simctl io "$UDID" screenshot "$OUT/$2.png"
  echo "captured $OUT/$2.png"
}

for MODE in light dark; do
  xcrun simctl ui "$UDID" appearance "$MODE" || true
  shot "-startTab home -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-today"
  shot "-startTab home -openPlayer -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-deck"
  shot "-startTab whale -openAsk -appearance $MODE -seedChatDemo -seedMusicDemo" "$MODE-mini-bar"
done

ls -l "$OUT"
