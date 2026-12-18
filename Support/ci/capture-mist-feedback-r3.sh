#!/usr/bin/env bash
# 雾光反馈 r3 截图：iPhone 16 Pro（402×874pt）浅色 / 深色各四张：
# 今天（新底栏顺序 + 多只自选一一对应）/ 探索（无问鲸·存待办）/
# 足迹「你这一天」/ 鲸对话页（顶部无摘要条）。
# 用法：Support/ci/capture-mist-feedback-r3.sh <GameMate.app 路径> [模拟器 UDID] [截图校验器路径]
# 说明：-seed* / -open* 只在截图流程生效，不读写真实会话；所有截图写入 DesignSnapshots/mist-feedback-r3/。
set -euo pipefail

APP="${1:?用法: $0 <GameMate.app> [UDID] [CHECKER]}"
UDID="${2:-}"
CHECKER="${3:-}"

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

OUT="DesignSnapshots/mist-feedback-r3"
mkdir -p "$OUT"
rm -f "$OUT"/*.png

xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
xcrun simctl erase "$UDID" >/dev/null 2>&1 || true
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
# 截图前预授权运动权限：即使系统因任何 CoreMotion 触达弹框，也不会遮挡截图
xcrun simctl privacy "$UDID" grant motion com.example.gamemate 2>/dev/null || true

# 预热一次，避免第一张拍到白色启动屏
xcrun simctl launch "$UDID" com.example.gamemate -startTab home -appearance light -seedMistDemo -seedMusicDemo -seedDiscoverDemo -seedFootprintDemo -seedChatDemo >/dev/null || true
sleep 15
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true

shot() {   # $1 = 启动参数, $2 = 文件名（不含后缀）
  xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
  sleep 1
  xcrun simctl launch "$UDID" com.example.gamemate -AppleLanguages "(zh-Hans)" -AppleLocale zh_CN $1 >/dev/null

  if [ -z "$CHECKER" ]; then
    sleep 18
    xcrun simctl io "$UDID" screenshot "$OUT/$2.png"
    echo "captured $OUT/$2.png"
    return 0
  fi

  # 先等首屏加载，再轮询到内容区通过校验；通过后隔 0.8s 复拍确认稳定。
  sleep 10
  local attempt=1
  local maxAttempts=24
  while [ "$attempt" -le "$maxAttempts" ]; do
    xcrun simctl io "$UDID" screenshot "$OUT/$2.png" >/dev/null 2>&1 || true
    if "$CHECKER" "$OUT/$2.png" >/tmp/mist-feedback-r3-check-one.txt 2>&1; then
      sleep 0.8
      xcrun simctl io "$UDID" screenshot "$OUT/$2.png" >/dev/null 2>&1 || true
      if "$CHECKER" "$OUT/$2.png" >/tmp/mist-feedback-r3-check-one.txt 2>&1; then
        echo "captured $OUT/$2.png (attempt $attempt; $(cat /tmp/mist-feedback-r3-check-one.txt))"
        return 0
      fi
    fi
    echo "waiting rendered content: $2 (attempt $attempt/$maxAttempts; $(cat /tmp/mist-feedback-r3-check-one.txt 2>/dev/null || true))"
    sleep 2
    attempt=$((attempt + 1))
  done
  echo "FAILED rendered check: $OUT/$2.png"
  return 1
}

for MODE in light dark; do
  xcrun simctl ui "$UDID" appearance "$MODE" || true

  shot "-startTab home -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-today"
  shot "-startTab discover -appearance $MODE -seedDiscoverDemo -seedMistDemo -seedMusicDemo" "$MODE-explore"
  shot "-startTab notes -seedFootprintDemo -appearance $MODE" "$MODE-footprint"
  shot "-startTab whale -openAsk -appearance $MODE -seedChatDemo" "$MODE-whale"
done

if [ -n "$CHECKER" ]; then
  for f in "$OUT"/*.png; do
    "$CHECKER" "$f"
  done
fi
ls -l "$OUT"
