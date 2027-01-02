#!/usr/bin/env bash
# 雾光 Phase 2 截图：iPhone 16 Pro（402×874pt）今天 / 全屏黑胶 / 探索 / 足迹 / 周结算 / 鲸 / 设置 / 加号面板 / 助手动作，浅色 + 深色。
# 用法：Support/ci/capture-mist-phase2.sh <GameMate.app 路径> [模拟器 UDID] [截图校验器路径]
# 说明：
# - 所有 -seed* / -open* / -footprintWeek / -briefingReadDemo 只在截图流程生效，不改变正常启动。
# - 传入第 3 个参数（Support/ci/check-mist-screenshot.swift 编译产物）时，每张图会轮询等待内容渲染并通过
#   内容区非白/亮度覆盖/暗部覆盖校验，再复拍一张确认稳定；未通过则重试，最终仍失败则以非 0 退出。
# - 不传校验器时退回固定等待（仅本地临时使用）。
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

OUT="DesignSnapshots/mist-phase2"
mkdir -p "$OUT"
rm -f "$OUT"/*.png

xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
xcrun simctl erase "$UDID" >/dev/null 2>&1 || true
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"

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
    if "$CHECKER" "$OUT/$2.png" >/tmp/mist-check-one.txt 2>&1; then
      sleep 0.8
      xcrun simctl io "$UDID" screenshot "$OUT/$2.png" >/dev/null 2>&1 || true
      if "$CHECKER" "$OUT/$2.png" >/tmp/mist-check-one.txt 2>&1; then
        echo "captured $OUT/$2.png (attempt $attempt; $(cat /tmp/mist-check-one.txt))"
        return 0
      fi
    fi
    echo "waiting rendered content: $2 (attempt $attempt/$maxAttempts; $(cat /tmp/mist-check-one.txt 2>/dev/null || true))"
    sleep 2
    attempt=$((attempt + 1))
  done
  echo "FAILED rendered check: $OUT/$2.png"
  return 1
}

for MODE in light dark; do
  xcrun simctl ui "$UDID" appearance "$MODE" || true

  shot "-startTab home -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-today"
  shot "-startTab home -appearance $MODE -seedMistDemo -briefingReadDemo -seedMusicDemo" "$MODE-today-read"
  shot "-startTab home -openPlayer -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-deck"

  shot "-startTab discover -appearance $MODE -seedDiscoverDemo -seedMistDemo -seedMusicDemo" "$MODE-explore"
  shot "-startTab discover -appearance $MODE -seedDiscoverDemo -seedMistDemo -briefingReadDemo -seedMusicDemo" "$MODE-explore-read"

  shot "-startTab notes -appearance $MODE -seedFootprintDemo -seedMusicDemo" "$MODE-footprint"
  shot "-startTab notes -footprintWeek -appearance $MODE -seedFootprintDemo -seedMusicDemo" "$MODE-footprint-week"

  shot "-startTab whale -openAsk -appearance $MODE -seedChatDemo -seedMusicDemo" "$MODE-whale"
  shot "-startTab whale -openAsk -openAddPanel -appearance $MODE -seedChatDemo -seedMusicDemo" "$MODE-add-panel"

  shot "-startTab home -openSettings -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-settings"
  shot "-startTab home -openActions -appearance $MODE -seedMistDemo -seedMusicDemo" "$MODE-actions"
done

if [ -n "$CHECKER" ]; then
  for f in "$OUT"/*.png; do
    "$CHECKER" "$f"
  done
fi
ls -l "$OUT"
