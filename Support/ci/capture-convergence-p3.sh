#!/usr/bin/env bash
# 能力收口 P3 的四张浅色截图：今日一刻三种 kind + 鲸的记忆中心。
# 用法：Support/ci/capture-convergence-p3.sh <GameMate.app 路径> [模拟器 UDID]
set -euo pipefail

APP="${1:?用法: $0 <GameMate.app> [UDID]}"
UDID="${2:-}"

if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl list devices available | grep -E "^ +iPhone" | head -1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' || true)
fi
if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl list devices available | grep -E "^ +iPad" | head -1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' || true)
fi
test -n "$UDID"
test -d "$APP"

OUT="DesignSnapshots/convergence-p3"
mkdir -p "$OUT"

xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"

# 预热一次，避免第一张拍到白色启动屏
xcrun simctl launch "$UDID" com.example.gamemate -startTab home -appearance light -seedHabitDemo >/dev/null || true
sleep 25
xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true

shot() {   # $1 = 启动参数, $2 = 文件名（不含后缀）
  xcrun simctl terminate "$UDID" com.example.gamemate 2>/dev/null || true
  xcrun simctl launch "$UDID" com.example.gamemate $1 >/dev/null
  sleep 20
  xcrun simctl io "$UDID" screenshot "$OUT/$2.png"
  echo "captured $OUT/$2.png"
}

shot "-startTab home -mockWeather -appearance light -seedHabitDemo -dailyMomentKind quiz" "today-quiz"
shot "-startTab home -mockWeather -appearance light -seedHabitDemo -dailyMomentKind excerpt" "today-excerpt"
shot "-startTab home -mockWeather -appearance light -seedHabitDemo -dailyMomentKind quote" "today-quote"
shot "-startTab home -mockWeather -appearance light -seedHabitDemo -openMemoryCenter" "memory-center"

ls -l "$OUT"