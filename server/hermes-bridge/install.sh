#!/usr/bin/env bash
# =============================================================================
# GameMate · 腾讯云 Hermes Agent 一键部署脚本（Ubuntu 24.04 LTS）
#
#   sudo ./install.sh --ip 1.2.3.4 --port 8443
#
# 做完的事：
#   1. 生成 10 年期自签 TLS 证书（带 subjectAltName = IP:<公网 IP>，iOS 硬要求）；
#   2. 生成 32 字节随机 Bearer Token，写进权限 600 的 config.env；
#   3. 把 bridge_server.py / daily_briefing.py 装到 /opt/gamemate-bridge；
#   4. 装好 gamemate-bridge.service（开机自启 + 崩溃重启 + 最小权限）；
#   5. 可选装好 gamemate-briefing.timer（每天定时拉云端干货简报）；
#   6. 在终端打印完整的一键配对串。
#
# 幂等：重复执行不会换掉已有证书和 Token（除非显式 --force-cert / --force-token）。
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- 默认值 -----------------------------------------------------------------

PUBLIC_IP=""
PORT="8443"
HERMES_URL="http://127.0.0.1:8642"
HERMES_BIN="hermes"
BIND_HOST="0.0.0.0"
CERT_KIND="ec"
BRIEFING_AT="07:30"
INSTALL_TIMER="1"
FORCE_CERT="0"
FORCE_TOKEN="0"

CONF_DIR="/etc/gamemate-bridge"
CONF_FILE="${CONF_DIR}/config.env"
DATA_DIR="/var/lib/gamemate-bridge"
OPT_DIR="/opt/gamemate-bridge"
SERVICE_USER="gamemate-bridge"
SERVICE_NAME="gamemate-bridge"
DAY_COUNT="3650"

# --- 输出小工具 -------------------------------------------------------------

if [[ -t 1 ]]; then
  C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_DIM=$'\033[2m'; C_END=$'\033[0m'
else
  C_OK=""; C_WARN=""; C_ERR=""; C_DIM=""; C_END=""
fi

info()  { printf '%s\n' "  $*"; }
ok()    { printf '%s\n' "${C_OK}✔${C_END} $*"; }
warn()  { printf '%s\n' "${C_WARN}!${C_END} $*"; }
fail()  { printf '%s\n' "${C_ERR}✘${C_END} $*" >&2; exit 1; }
step()  { printf '\n%s\n' "${C_OK}▸ $*${C_END}"; }

usage() {
  cat <<'EOF'
用法：sudo ./install.sh [选项]

  --ip <IP>                公网 IP；不给就自动探测（推荐显式给，探测可能失败）
  --port <PORT>            TLS 监听端口，默认 8443（避开大陆 80/443 备案要求）
  --bind <ADDR>            监听地址，默认 0.0.0.0
  --hermes-url <URL>       本机 Hermes OpenAI 兼容 Gateway，默认 http://127.0.0.1:8642
  --hermes-bin <PATH>      hermes CLI 路径，默认从 PATH 找 `hermes`
  --cert-kind <ec|rsa>     证书算法，ec = ECDSA P-256（默认），rsa = RSA 2048
  --briefing-at <HH:MM>    每日简报时间，默认 07:30
  --no-timer               不安装每日简报定时器
  --force-cert             强制重新生成证书（手机要重新配对！）
  --force-token            强制换一个新 Token（手机要重新配对！）
  --conf-dir <DIR>         配置目录，默认 /etc/gamemate-bridge
  --data-dir <DIR>         数据目录，默认 /var/lib/gamemate-bridge
  --opt-dir <DIR>          程序目录，默认 /opt/gamemate-bridge
  -h, --help               看这个帮助

重复执行是安全的：已有证书与 Token 会原样保留。
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ip) PUBLIC_IP="${2:-}"; shift 2 ;;
    --port) PORT="${2:-}"; shift 2 ;;
    --bind) BIND_HOST="${2:-}"; shift 2 ;;
    --hermes-url) HERMES_URL="${2:-}"; shift 2 ;;
    --hermes-bin) HERMES_BIN="${2:-}"; shift 2 ;;
    --cert-kind) CERT_KIND="${2:-}"; shift 2 ;;
    --briefing-at) BRIEFING_AT="${2:-}"; shift 2 ;;
    --no-timer) INSTALL_TIMER="0"; shift ;;
    --force-cert) FORCE_CERT="1"; shift ;;
    --force-token) FORCE_TOKEN="1"; shift ;;
    --conf-dir) CONF_DIR="${2:-}"; shift 2; CONF_FILE="${CONF_DIR}/config.env" ;;
    --data-dir) DATA_DIR="${2:-}"; shift 2 ;;
    --opt-dir) OPT_DIR="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "不认识的参数：$1（用 --help 看用法）" ;;
  esac
done

CONF_FILE="${CONF_DIR}/config.env"
CERT_FILE="${CONF_DIR}/tls.crt"
KEY_FILE="${CONF_DIR}/tls.key"

# --- 前置检查 ---------------------------------------------------------------

step "检查环境"

[[ "$(id -u)" -eq 0 ]] || fail "请用 root 跑：sudo ./install.sh --ip <公网IP>"
[[ -f "${SCRIPT_DIR}/bridge_server.py" ]] || fail "找不到 ${SCRIPT_DIR}/bridge_server.py，请在 server/hermes-bridge 目录里执行"

command -v openssl >/dev/null 2>&1 || fail "缺 openssl。先跑：apt-get update && apt-get install -y openssl"
command -v systemctl >/dev/null 2>&1 || fail "这台机器没有 systemd，本脚本按 Ubuntu 24.04 写的"
command -v python3 >/dev/null 2>&1 || fail "缺 python3。先跑：apt-get install -y python3"
ok "root / openssl / systemd / python3 都在"

[[ "$PORT" =~ ^[0-9]+$ ]] || fail "--port 必须是数字"
(( PORT >= 1 && PORT <= 65535 )) || fail "--port 必须落在 1..65535"
if (( PORT < 1024 )); then
  warn "端口 $PORT 低于 1024，需要 CAP_NET_BIND_SERVICE；建议用 8443"
fi
[[ "$CERT_KIND" == "ec" || "$CERT_KIND" == "rsa" ]] || fail "--cert-kind 只能是 ec 或 rsa"
[[ "$BRIEFING_AT" =~ ^[0-2][0-9]:[0-5][0-9]$ ]] || fail "--briefing-at 要用 HH:MM，比如 07:30"

# --- 探测公网 IP ------------------------------------------------------------

detect_public_ip() {
  local candidate=""
  for probe in "https://api.ipify.org" "https://ifconfig.me/ip" "https://icanhazip.com"; do
    if command -v curl >/dev/null 2>&1; then
      candidate="$(curl -fsS --max-time 5 "$probe" 2>/dev/null | tr -d '[:space:]' || true)"
    elif command -v wget >/dev/null 2>&1; then
      candidate="$(wget -qO- --timeout=5 "$probe" 2>/dev/null | tr -d '[:space:]' || true)"
    fi
    if [[ "$candidate" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  # 最后的兜底：看默认路由出口地址（内网地址，至少能起服务，但手机连不上 NAT 后面的它）
  if command -v ip >/dev/null 2>&1; then
    candidate="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
    if [[ -n "$candidate" ]]; then
      printf '%s' "$candidate"
      return 0
    fi
  fi
  return 1
}

if [[ -z "$PUBLIC_IP" ]]; then
  step "自动探测公网 IP"
  if PUBLIC_IP="$(detect_public_ip)"; then
    ok "探测到：$PUBLIC_IP"
    if [[ "$PUBLIC_IP" == 10.* || "$PUBLIC_IP" == 192.168.* || "$PUBLIC_IP" == 172.1[6-9].* || "$PUBLIC_IP" == 172.2[0-9].* || "$PUBLIC_IP" == 172.3[01].* || "$PUBLIC_IP" == 127.* ]]; then
      warn "这是内网地址，手机走公网连不上。请显式给：--ip <腾讯云控制台上的公网 IP>"
    fi
  else
    fail "自动探测公网 IP 失败，请显式指定：--ip <公网IP>"
  fi
else
  ok "使用指定公网 IP：$PUBLIC_IP"
fi

if [[ ! "$PUBLIC_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
  fail "--ip 需要是 IPv4 公网地址（当前：$PUBLIC_IP）"
fi

# --- 目录与服务用户 ---------------------------------------------------------

step "准备目录与服务用户"

install -d -m 700 -o root -g root "$CONF_DIR"
install -d -m 750 -o root -g root "$OPT_DIR"
install -d -m 750 -o root -g root "$DATA_DIR"

if ! id -u "$SERVICE_USER" >/dev/null 2>&1; then
  useradd --system --no-create-home --home-dir "$DATA_DIR" --shell /usr/sbin/nologin "$SERVICE_USER" \
    || fail "创建系统用户 $SERVICE_USER 失败"
  ok "创建系统用户 $SERVICE_USER"
else
  ok "系统用户 $SERVICE_USER 已存在"
fi

install -d -m 750 -o "$SERVICE_USER" -g "$SERVICE_USER" "$DATA_DIR"
install -d -m 750 -o "$SERVICE_USER" -g "$SERVICE_USER" "$DATA_DIR/tasks"
install -d -m 750 -o "$SERVICE_USER" -g "$SERVICE_USER" "$DATA_DIR/briefings"
install -d -m 750 -o "$SERVICE_USER" -g "$SERVICE_USER" "$DATA_DIR/backup"
# 服务用户要能读到证书和配置
chgrp "$SERVICE_USER" "$CONF_DIR"
chmod 750 "$CONF_DIR"
ok "$CONF_DIR / $OPT_DIR / $DATA_DIR 就绪（最小权限，凭据只给服务用户组可读）"

# --- 自签 TLS 证书 ----------------------------------------------------------

step "自签 TLS 证书（带 subjectAltName = IP:${PUBLIC_IP}）"

need_cert="0"
if [[ "$FORCE_CERT" == "1" ]]; then
  need_cert="1"
  info "按 --force-cert 重新生成"
elif [[ ! -f "$CERT_FILE" || ! -f "$KEY_FILE" ]]; then
  need_cert="1"
  info "还没有证书，生成一张"
elif ! openssl x509 -in "$CERT_FILE" -noout -text 2>/dev/null | grep -q "IP Address:${PUBLIC_IP}"; then
  need_cert="1"
  info "已有证书的 SAN 里没有 ${PUBLIC_IP}，重新生成"
fi

if [[ "$need_cert" == "1" ]]; then
  SUBJ="/CN=${PUBLIC_IP}/O=GameMate Hermes Bridge"
  if [[ "$CERT_KIND" == "ec" ]]; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
      -sha256 -days "$DAY_COUNT" -nodes \
      -keyout "$KEY_FILE" -out "$CERT_FILE" \
      -subj "$SUBJ" -addext "subjectAltName=IP:${PUBLIC_IP}" >/dev/null 2>&1 \
      || fail "生成 ECDSA 证书失败"
  else
    openssl req -x509 -newkey rsa:2048 -sha256 -days "$DAY_COUNT" -nodes \
      -keyout "$KEY_FILE" -out "$CERT_FILE" \
      -subj "$SUBJ" -addext "subjectAltName=IP:${PUBLIC_IP}" >/dev/null 2>&1 \
      || fail "生成 RSA 证书失败"
  fi
  ok "证书已生成（${CERT_KIND}，10 年）"
else
  ok "复用已有证书（IP 与 SAN 都没变）"
fi

# 私钥只给 root + 服务用户组读
chown root:"$SERVICE_USER" "$CERT_FILE" "$KEY_FILE"
chmod 644 "$CERT_FILE"
chmod 640 "$KEY_FILE"

SAN_LINE="$(openssl x509 -in "$CERT_FILE" -noout -text | grep -A1 'Subject Alternative Name' | tail -n1 | xargs || true)"
[[ "$SAN_LINE" == *"IP Address:${PUBLIC_IP}"* ]] || fail "证书 SAN 校验失败（拿到：${SAN_LINE}）"
ok "SAN 校验通过：$SAN_LINE"

FINGERPRINT="$(openssl x509 -in "$CERT_FILE" -noout -fingerprint -sha256 \
  | sed 's/^.*=//' | tr -d ':' | tr 'A-F' 'a-f' | tr -d '[:space:]')"
[[ "$FINGERPRINT" =~ ^[0-9a-f]{64}$ ]] || fail "算出来的指纹不是 64 位 hex（拿到：$FINGERPRINT）"
ok "SHA-256 指纹：$FINGERPRINT"

# --- Bearer Token ------------------------------------------------------------

step "Bearer Token"

BEARER_TOKEN=""
if [[ "$FORCE_TOKEN" != "1" && -f "$CONF_FILE" ]]; then
  BEARER_TOKEN="$(grep -E '^BRIDGE_TOKEN=' "$CONF_FILE" | head -n1 | cut -d= -f2- || true)"
fi

if [[ -n "$BEARER_TOKEN" ]]; then
  ok "复用已有 Token（长度 ${#BEARER_TOKEN}）"
else
  BEARER_TOKEN="$(openssl rand -hex 32)"
  ok "生成新的 32 字节随机 Token（64 位 hex）"
fi

[[ "$BEARER_TOKEN" =~ ^[0-9a-f]{64}$ ]] || fail "Token 不是 64 位 hex，请用 --force-token 重新生成"

# --- 写 config.env ----------------------------------------------------------

step "写配置（权限 600）"

umask_old="$(umask)"
umask 077
cat > "$CONF_FILE" <<EOF
# GameMate Hermes Bridge —— 由 install.sh 生成，${DAY_COUNT} 天不用动。
# 这个文件里有 Bearer Token，权限必须是 600，别提交到任何仓库。
BRIDGE_HOST=${BIND_HOST}
BRIDGE_PORT=${PORT}
BRIDGE_CERT_FILE=${CERT_FILE}
BRIDGE_KEY_FILE=${KEY_FILE}
BRIDGE_TOKEN=${BEARER_TOKEN}
BRIDGE_PUBLIC_IP=${PUBLIC_IP}
BRIDGE_DATA_DIR=${DATA_DIR}
BRIDGE_BRIEFING_DIR=${DATA_DIR}/briefings
HERMES_URL=${HERMES_URL}
HERMES_BIN=${HERMES_BIN}
BRIDGE_RATE_LIMIT=60
BRIDGE_AUTH_FAIL_LIMIT=10
BRIDGE_AUTH_LOCK_SECONDS=600
DEFAULT_BRIEFING_AT=${BRIEFING_AT}
EOF
umask "$umask_old"

chown root:"$SERVICE_USER" "$CONF_FILE"
chmod 600 "$CONF_FILE"
ok "$CONF_FILE（600）"

# --- 安装程序 ---------------------------------------------------------------

step "安装程序到 $OPT_DIR"

install -m 750 -o root -g root "${SCRIPT_DIR}/bridge_server.py" "${OPT_DIR}/bridge_server.py"
install -m 750 -o root -g root "${SCRIPT_DIR}/daily_briefing.py" "${OPT_DIR}/daily_briefing.py"
if [[ -f "${SCRIPT_DIR}/README.md" ]]; then
  install -m 640 -o root -g root "${SCRIPT_DIR}/README.md" "${OPT_DIR}/README.md"
fi
ok "已安装 bridge_server.py / daily_briefing.py"

if ! runuser -u "$SERVICE_USER" -- python3 "${OPT_DIR}/bridge_server.py" --config "$CONF_FILE" --check >/dev/null 2>&1; then
  warn "配置自检没通过，下面手动看一遍："
  runuser -u "$SERVICE_USER" -- python3 "${OPT_DIR}/bridge_server.py" --config "$CONF_FILE" --check || true
fi

# --- systemd：网关 -----------------------------------------------------------

step "配置 gamemate-bridge.service"

cat > "/etc/systemd/system/${SERVICE_NAME}.service" <<EOF
[Unit]
Description=GameMate Hermes Bridge（纯公网 IP + 自签证书指纹 Pinning）
Documentation=https://github.com/winbot001/GameMate
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
EnvironmentFile=${CONF_FILE}
ExecStart=/usr/bin/python3 ${OPT_DIR}/bridge_server.py --config ${CONF_FILE}
Restart=always
RestartSec=3
TimeoutStopSec=10

# 最小权限：只允许写自己的数据目录，系统其余部分只读
NoNewPrivileges=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectSystem=strict
ProtectHome=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=yes
LockPersonality=yes
UMask=0077
ReadWritePaths=${DATA_DIR}
# 降级调用本机 hermes CLI 时需要能执行它；只用 Gateway 的话这段可以删掉
ReadOnlyPaths=/usr/local/bin /usr/bin /opt

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "${SERVICE_NAME}.service" >/dev/null
systemctl restart "${SERVICE_NAME}.service"
sleep 1
if systemctl is-active --quiet "${SERVICE_NAME}.service"; then
  ok "gamemate-bridge 已启动（开机自启 + 崩溃自动重启）"
else
  warn "服务没起来，看日志：journalctl -u ${SERVICE_NAME} -n 50 --no-pager"
fi

# --- systemd：每日简报定时器 -------------------------------------------------

if [[ "$INSTALL_TIMER" == "1" ]]; then
  step "配置 gamemate-briefing.timer（每天 ${BRIEFING_AT}）"

  cat > "/etc/systemd/system/gamemate-briefing.service" <<EOF
[Unit]
Description=GameMate 云端每日简报生成
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
User=${SERVICE_USER}
Group=${SERVICE_USER}
EnvironmentFile=${CONF_FILE}
ExecStart=/usr/bin/python3 ${OPT_DIR}/daily_briefing.py --config ${CONF_FILE} --topic 今日干货
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=${DATA_DIR}
UMask=0077
EOF

  cat > "/etc/systemd/system/gamemate-briefing.timer" <<EOF
[Unit]
Description=GameMate 云端每日简报定时器

[Timer]
OnCalendar=*-*-* ${BRIEFING_AT}:00
Persistent=true
RandomizedDelaySec=600
Unit=gamemate-briefing.service

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  systemctl enable --now gamemate-briefing.timer >/dev/null
  ok "gamemate-briefing.timer 已启用（下次：$(systemctl show -p NextElapseUSecRealtime --value gamemate-briefing.timer 2>/dev/null || echo '见 systemctl list-timers')）"
else
  info "按 --no-timer 跳过每日简报定时器"
fi

# --- 防火墙 -----------------------------------------------------------------

step "防火墙"

if command -v ufw >/dev/null 2>&1; then
  if ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw allow "${PORT}/tcp" >/dev/null 2>&1 && ok "ufw 已放行 ${PORT}/tcp" || warn "ufw 放行失败，手动跑：ufw allow ${PORT}/tcp"
  else
    info "ufw 没启用，跳过（腾讯云轻量记得在控制台「防火墙」里放行 ${PORT}/tcp）"
  fi
else
  info "这台机器没装 ufw（腾讯云轻量请在控制台「防火墙」里放行 ${PORT}/tcp）"
fi

# --- 收尾：打印配对串 --------------------------------------------------------

PAIR_URL="gamemate-cloud://pair?v=1&host=${PUBLIC_IP}&port=${PORT}&token=${BEARER_TOKEN}&sha256=${FINGERPRINT}"
LOCAL_FP="$(openssl x509 -in "$CERT_FILE" -noout -fingerprint -sha256 | sed 's/^.*=//' | tr 'A-F' 'a-f' | tr -d '[:space:]')"
[[ "$LOCAL_FP" == "$FINGERPRINT" ]] || fail "指纹自检不一致，别配对，先查证书"

cat <<EOF

${C_OK}══════════════════════════════════════════════════════════════${C_END}
${C_OK}  GameMate 云端引擎已就绪${C_END}
${C_OK}══════════════════════════════════════════════════════════════${C_END}

  地址      https://${PUBLIC_IP}:${PORT}
  证书指纹  ${FINGERPRINT}
  数据目录  ${DATA_DIR}
  配置文件  ${CONF_FILE}（600）

${C_WARN}防呆三件事，不照做手机一定连不上：${C_END}
  1. 腾讯云控制台 → 轻量应用服务器 → 防火墙 → 放行 TCP ${PORT}
     （大陆机器 80/443 要备案，所以默认走 ${PORT}）
  2. 手机和服务器必须走公网。先在自己电脑上验一下：
       curl -k https://${PUBLIC_IP}:${PORT}/v1/health
     能返回 JSON 才算通；连不上就是防火墙/安全组没开。
  3. 这个指纹是「只认这一张证书」的钥匙。以后重新生成证书（--force-cert）
     指纹就变了，手机上要重新配对一次，否则会被 Pinning 直接拒绝。

${C_OK}① 复制下面这一整行（它就是配对串，不要换行、不要加空格）：${C_END}

${PAIR_URL}

${C_OK}② 打开 iPhone 上的「鲸」→ 设置 → 云端引擎（腾讯云 Hermes）→ 粘贴配置串配对${C_END}
${C_OK}③ 回到设置页点「测试连接」，看到延迟毫秒数就成功了${C_END}

${C_DIM}── 运维常用命令 ─────────────────────────────────────────────${C_END}
  看状态    systemctl status ${SERVICE_NAME} --no-pager
  看日志    journalctl -u ${SERVICE_NAME} -n 80 --no-pager -f
  重启      systemctl restart ${SERVICE_NAME}
  停掉      systemctl stop ${SERVICE_NAME}
  看指纹    openssl x509 -in ${CERT_FILE} -noout -fingerprint -sha256
  看定时器  systemctl list-timers gamemate-briefing.timer
  手动跑简报 systemctl start gamemate-briefing.service

${C_DIM}── 安全建议（强烈建议做）──────────────────────────────────${C_END}
  1. 改用密钥登录并禁用密码登录：
       # 本机生成（如果你还没密钥）：
       ssh-keygen -t ed25519 -C gamemate
       # 把公钥传上去：
       ssh-copy-id -i ~/.ssh/id_ed25519.pub ubuntu@${PUBLIC_IP}
       # 确认能免密登录后，再禁用密码：
       sudo sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
       sudo sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config
       sudo systemctl restart ssh
  2. 只放行 ${PORT} 和你的 SSH 端口，别把 22 全公网裸奔（腾讯云防火墙可限制源 IP）。
  3. ${CONF_FILE} 里有 Token，权限保持 600，别 cat 到聊天窗口里。
  4. 换 Token：sudo ./install.sh --ip ${PUBLIC_IP} --force-token（手机要重新配对）。

EOF