#!/usr/bin/env bash
# 雾光实时语音入口截图：iPhone 16 Pro（402×874pt）鲸页顶栏 + 设置首页，浅色 / 深色各一张。
# 用法：Support/ci/capture-whale-voice.sh <GameMate.app 路径> <输出目录> [截图校验器路径] [模拟器 UDID]
# 说明：启动参数仅用于截图演示（-seedChatDemo / -seedMusicDemo），不读写真实会话。
set -euo pipefail

APP="${1:?用法: $0 <GameMate.app> <输出目录> [CHECKER] [UDID]}"
OUT="${2:?用法: $0 <GameMate.app> <输出目录> [CHECKER] [UDID]}"
CHECKER="${3:-}"
UDID="${4:-}"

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
if [ -n "$CHECKER" ]; then
  test -x "$CHECKER" || { echo "校验器不可执行：$CHECKER"; exit 1; }
fi

mkdir -p "$OUT"
rm -f "$OUT"/*.png

xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
xcrun simctl erase "$UDID" >/dev/null 2>&1 || true
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"

# 预热一次，避免第一张拍到白色启动屏
xcrun simctl launch "$UDID" com.example.gamemate -startTab whale -openAsk -appearance light -seedChatDemo -seedMusicDemo >/dev/null || true
sleep 15
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true

shot() {   # $1 = 启动参数, $2 = 文件名（不含后缀）
  xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
  sleep 2
  xcrun simctl launch "$UDID" com.example.gamemate -AppleLanguages "(zh-Hans)" -AppleLocale zh_CN $1 >/dev/null

  sleep 10
  local attempt=1
  local maxAttempts=24
  while [ "$attempt" -le "$maxAttempts" ]; do
    xcrun simctl io "$UDID" screenshot "$OUT/$2.png" >/dev/null 2>&1 || true
    if [ -z "$CHECKER" ] || "$CHECKER" "$OUT/$2.png" >/tmp/whale-check-one.txt 2>&1; then
      sleep 0.8
      xcrun simctl io "$UDID" screenshot "$OUT/$2.png" >/dev/null 2>&1 || true
      if [ -z "$CHECKER" ] || "$CHECKER" "$OUT/$2.png" >/tmp/whale-check-one.txt 2>&1; then
        echo "captured $OUT/$2.png (attempt $attempt; $(cat /tmp/whale-check-one.txt 2>/dev/null || true))"
        return 0
      fi
    fi
    echo "waiting rendered content: $2 (attempt $attempt/$maxAttempts; $(cat /tmp/whale-check-one.txt 2>/dev/null || true))"
    sleep 2
    attempt=$((attempt + 1))
  done
  echo "FAILED rendered check: $OUT/$2.png"
  return 1
}

for MODE in light dark; do
  xcrun simctl ui "$UDID" appearance "$MODE" || true
  shot "-startTab whale -openAsk -appearance $MODE -seedChatDemo -seedMusicDemo" "$MODE-whale"
  shot "-startTab home -openSettings -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-settings"
done

if [ -n "$CHECKER" ]; then
  for f in "$OUT"/*.png; do
    "$CHECKER" "$f"
  done
fi
ls -l "$OUT"
