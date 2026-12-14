#!/bin/bash
# 模拟器启动冒烟自检：真正启动 GameMate.app，确认进程「活着」，并抓出崩溃栈。
#
# 背景：以前 ios-ipa 只做「编译 + 单测」，从没真正把 App 装在模拟器里跑起来，
# 于是出现过「编译全绿、装上真机启动即闪退」。这个脚本把启动存活变成 CI 的硬门槛：
#   1. 装包 → 用 simctl launch 真启动
#   2. 等若干秒后用 launchctl list 确认进程仍存活（不是启动后立刻退出）
#   3. 扫 DiagnosticReports 里本次新增的 GameMate*.ips，有就打印异常类型 / 终止原因 / 崩溃线程栈
#   4. 任一场景退出或有崩溃报告 → 退出码 1
#
# 所有外部命令都有硬超时（perl alarm），模拟器偶尔抽风也不会把构建卡死。
#
# 用法：Support/ci/simulator-smoke.sh <GameMate.app 路径> [启动等待秒数]
set -o pipefail

APP_PATH="$1"
WAIT_SECONDS="${2:-8}"
BUNDLE_ID="com.example.gamemate"
LOG_DIR="${SMOKE_LOG_DIR:-smoke-logs}"

if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
  echo "❌ 找不到模拟器 App 包：'$APP_PATH'"
  exit 1
fi

mkdir -p "$LOG_DIR"

now() { date +%H:%M:%S; }

# 带硬超时的命令执行：run_bounded <秒> <命令...>
run_bounded() {
  local limit="$1"
  shift
  perl -e 'alarm shift; exec @ARGV' "$limit" "$@" 2>&1
}

echo "===== 模拟器启动冒烟 ====="
echo "App: $APP_PATH"
echo "等待秒数: $WAIT_SECONDS"
echo "日志目录: $LOG_DIR"

# 优先 iPhone；镜像里没有 iPhone 才退回 iPad（工程是通用 App）
DEVICE_LINE=$(run_bounded 120 xcrun simctl list devices available | grep -E "^ +iPhone" | head -1)
if [ -z "$DEVICE_LINE" ]; then
  DEVICE_LINE=$(run_bounded 120 xcrun simctl list devices available | grep -E "^ +iPad" | head -1)
fi
UDID=$(echo "$DEVICE_LINE" | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/')
if [ -z "$UDID" ]; then
  echo "❌ 没有可用的 iOS 模拟器："
  run_bounded 120 xcrun simctl list devices available
  exit 1
fi
echo "模拟器: $UDID -- $DEVICE_LINE"

HOST_CRASH_DIR="$HOME/Library/Logs/DiagnosticReports"
SIM_CRASH_DIR="$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Library/Logs/DiagnosticReports"
SIM_CRASH_DIR2="$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Library/Logs/CrashReporter"

snapshot_crashes() {  # 列出当前已存在的崩溃报告文件
  for dir in "$HOST_CRASH_DIR" "$SIM_CRASH_DIR" "$SIM_CRASH_DIR2"; do
    if [ -d "$dir" ]; then
      find "$dir" -maxdepth 1 \( -name 'GameMate*.ips' -o -name 'GameMate*.crash' \) 2>/dev/null || true
    fi
  done | sort
}

BEFORE=$(snapshot_crashes)

echo "[$(now)] 启动模拟器…"
run_bounded 90 xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
run_bounded 300 xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1 || true
run_bounded 60 xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
run_bounded 60 xcrun simctl uninstall "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true

if ! run_bounded 180 xcrun simctl install "$UDID" "$APP_PATH"; then
  echo "❌ 安装失败：$APP_PATH"
  exit 1
fi
echo "[$(now)] ✅ 安装完成"

# 进程是否还在活着。
# 首选：simctl launch 打印的 pid 就是宿主进程号，崩了（被 launchd_sim 回收）就 kill -0 不到。
# 兜底：模拟器内 launchctl list 里还能看到 UIKitApplication:<bundle id>。
# 两个口径取「或」，避免 launchctl 偶尔没刷新造成假红。
launch_pid_of() {  # $1 = simctl launch 输出
  echo "$1" | sed -nE 's/.*: ([0-9]+)$/\1/p' | head -1
}

is_alive() {  # $1 = pid（可为空）
  local pid="${1:-}"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    return 0
  fi
  local listing
  listing=$(run_bounded 60 xcrun simctl spawn "$UDID" launchctl list)
  echo "$listing" | grep -q "$BUNDLE_ID"
}

FAILED=0
FAILED_SCENARIOS=""

# 只在失败时调用：从模拟器系统日志里捞致命错误那几行（有硬超时，平时不跑）
print_crash_hint() {
  echo "--- 模拟器系统日志里的致命错误线索 ---"
  run_bounded 150 xcrun simctl spawn "$UDID" log show --last 2m --style compact \
    --predicate 'process == "GameMate"' 2>/dev/null \
    | grep -aE 'Fatal error|range|Range|SIGABRT|Termination|Assertion|precondition|Crash|abort' \
    | grep -av 'BackBoard\|FrontBoard\|KeyboardArbiter' \
    | tail -15 || true
  echo "--- 线索结束 ---"
}

# 场景名|启动参数
SCENARIOS=(
  "启动首页|-startTab home"
  "探索页|-startTab discover"
  "足迹·状态|-startTab notes -startSegment status"
  "足迹·待办|-startTab notes -startSegment todo"
  "足迹·日记|-startTab notes -startSegment diary"
  "足迹·动作|-startTab notes -startSegment actions"
  "常驻 Ask 层|-startTab home -openAsk"
)

INDEX=0
TOTAL=${#SCENARIOS[@]}
for scenario in "${SCENARIOS[@]}"; do
  NAME="${scenario%%|*}"
  ARGS="${scenario#*|}"
  INDEX=$((INDEX + 1))
  LAUNCH_LOG="$LOG_DIR/launch-$INDEX.txt"

  echo ""
  echo "[$(now)] ----- [$INDEX/$TOTAL] $NAME  (参数: $ARGS) -----"

  run_bounded 60 xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1

  # shellcheck disable=SC2086
  LAUNCH_OUT=$(run_bounded 90 xcrun simctl launch "$UDID" "$BUNDLE_ID" $ARGS)
  if ! echo "$LAUNCH_OUT" | grep -q "$BUNDLE_ID"; then
    echo "[$(now)] 启动失败，2 秒后重试一次：$LAUNCH_OUT"
    sleep 2
    # shellcheck disable=SC2086
    LAUNCH_OUT=$(run_bounded 90 xcrun simctl launch "$UDID" "$BUNDLE_ID" $ARGS)
  fi
  echo "$LAUNCH_OUT" >"$LAUNCH_LOG"
  if ! echo "$LAUNCH_OUT" | grep -q "$BUNDLE_ID"; then
    echo "❌ 启动命令本身失败：$LAUNCH_OUT"
    FAILED=1
    FAILED_SCENARIOS="$FAILED_SCENARIOS $NAME"
    continue
  fi
  APP_PID=$(launch_pid_of "$LAUNCH_OUT")
  echo "[$(now)] launch: $LAUNCH_OUT (pid=$APP_PID)"

  sleep "$WAIT_SECONDS"

  if is_alive "$APP_PID"; then
    echo "[$(now)] ✅ 进程存活（${WAIT_SECONDS}s 后仍在运行）"
  else
    echo "[$(now)] ❌ 进程已退出（启动即闪退）"
    FAILED=1
    FAILED_SCENARIOS="$FAILED_SCENARIOS $NAME"
    print_crash_hint
    snapshot_crashes | tail -3
  fi

  run_bounded 60 xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1
  sleep 1
done

# 收尾：把本次新产生的崩溃报告与关键字段全部打印出来
AFTER=$(snapshot_crashes)
NEW_CRASHES=""
if [ -n "$AFTER" ]; then
  if [ -z "$BEFORE" ]; then
    NEW_CRASHES="$AFTER"
  else
    NEW_CRASHES=$(grep -Fxv -f <(echo "$BEFORE") <(echo "$AFTER") || true)
  fi
fi

echo ""
echo "===== 崩溃报告检查 ====="
if [ -n "$NEW_CRASHES" ]; then
  FAILED=1
  echo "❌ 本次新增崩溃报告："
  echo "$NEW_CRASHES"
  for report in $NEW_CRASHES; do
    echo ""
    echo "----- $report -----"
    cp "$report" "$LOG_DIR/" 2>/dev/null || true
    head -c 20000 "$report" || true
    echo ""
    echo "----- 解析后的关键字段（Exception / Termination / asi / 崩溃线程栈）-----"
    python3 - "$report" <<'PY' || true
import json, sys
path = sys.argv[1]
raw = open(path, 'r', encoding='utf-8', errors='replace').read()
parts = raw.split('\n', 1)
body = parts[1] if len(parts) > 1 else raw
try:
    d = json.loads(body)
except Exception:
    print(raw[:8000])
    sys.exit(0)
print('exception:', json.dumps(d.get('exception', {}), ensure_ascii=False))
print('termination:', json.dumps(d.get('termination', {}), ensure_ascii=False))
print('asi:', json.dumps(d.get('asi', {}), ensure_ascii=False))
ft = d.get('faultingThread', 0)
print('faultingThread:', ft)
threads = d.get('threads', [])
images = d.get('usedImages') or []
for i, t in enumerate(threads):
    mark = '>>>' if i == ft else '   '
    print(f'{mark} thread {i} {t.get("name") or t.get("queue") or ""} triggered={t.get("triggered")}')
    for f in (t.get('frames', []) or [])[:40]:
        idx = f.get('imageIndex', 0)
        img = images[idx] if idx < len(images) else {}
        print('     ', (img or {}).get('name', '?'), f.get('symbol', '?'), f.get('imageOffset', ''))
PY
  done
else
  echo "✅ 没有新增 GameMate 崩溃报告"
fi

echo ""
if [ "$FAILED" != "0" ]; then
  echo "❌ 模拟器启动冒烟失败，问题场景：$FAILED_SCENARIOS"
  echo "（日志都在 $LOG_DIR/）"
  exit 1
fi
echo "✅ 模拟器启动冒烟全部通过：首页 / 探索 / 足迹四段 / Ask 层均启动存活，无崩溃报告"
exit 0