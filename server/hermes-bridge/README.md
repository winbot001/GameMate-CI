# GameMate · 腾讯云 Hermes Agent 云端引擎（一键部署）

给 iPhone 上的「鲸」加一颗 **7×24 小时在线的大脑**：纯公网 IP 直连、自签证书、
证书指纹 Pinning（只认这一张证书）、Bearer Token 鉴权，全程不需要域名、不需要备案。

- 目标系统：**腾讯云轻量应用服务器 · Ubuntu 24.04 LTS**（含 Hermes Agent）
- 监听端口：默认 **8443**（大陆备案卡的是 80/443，所以走这个口）
- 依赖：只用 `openssl` + `python3` 标准库，**零 pip 安装**
- 本目录不落任何真实凭据：IP / Token / 证书全是装机时现场生成

---

## 三步上线

### ① 在腾讯云轻量终端跑一键脚本，并放行一个端口

腾讯云控制台 → 轻量应用服务器 → 你的实例 → 登录终端（或 `ssh ubuntu@<公网IP>`），然后：

```bash
# 把 server/hermes-bridge 整个目录传上来（任选一种）
git clone https://github.com/winbot001/GameMate.git
cd GameMate/server/hermes-bridge

# 一键装（把 1.2.3.4 换成控制台上的公网 IP）
sudo ./install.sh --ip 1.2.3.4 --port 8443
```

脚本会自己做完这些事：生成 10 年期自签证书（`subjectAltName = IP:1.2.3.4`）、
生成 64 位 hex 的 Bearer Token（写进权限 `600` 的 `/etc/gamemate-bridge/config.env`）、
装好 `gamemate-bridge.service`（开机自启 + 崩溃重启 + 最小权限用户）、
可选装好 `gamemate-briefing.timer`（每天 07:30 生成云端干货简报）。

**同一个端口必须放行两次**，少一次手机都连不上：

1. 腾讯云控制台 → 轻量应用服务器 → 防火墙 → 添加规则 → `TCP:8443` → 放行
2. 机器上的 ufw（脚本会自动帮你加，没启用也提醒你了）

自检（在你自己的电脑上跑，能返回 JSON 才算通）：

```bash
curl -k https://1.2.3.4:8443/v1/health
```

返回 `{"error":{"code":"unauthorized",...}}` 也是**正常**的——说明 TLS 通了，
只是这个 curl 没带 Token。连不上就是防火墙/安全组没开。

### ② 复制终端最后打印的 `gamemate-cloud://pair?...` 配置串

脚本末尾会打印一行，长这样（下面全是占位符，真值只在你的终端里）：

```
gamemate-cloud://pair?v=1&host=1.2.3.4&port=8443&token=<64位hex>&sha256=<64位hex>
```

一整行直接复制，**别换行、别加空格**。

### ③ 粘贴进 iPhone「鲸」→ 设置 → 云端引擎（腾讯云 Hermes）

点「粘贴配置串配对」，App 会自动从剪贴板读那串 `gamemate-cloud://pair?...` 并保存。
保存后回到设置页点「测试连接」，看到延迟毫秒数就成功了。

退出设置，回到对话页：只有配对成功之后，顶栏才会出现「本地 / 云端」切换胶囊。
没配对的时候它完全不出现，App 100% 还是原来那个纯本地引擎。

---

## 装完之后长什么样

```
/etc/gamemate-bridge/
  config.env      # 600，里面有 Bearer Token，别外传
  tls.crt         # 自签证书（含 SAN = IP:<公网IP>）
  tls.key         # 640，私钥
/opt/gamemate-bridge/
  bridge_server.py
  daily_briefing.py
/var/lib/gamemate-bridge/     # 服务用户可写
  tasks/          # 云端异步重任务（App 关了也继续跑）
  briefings/      # 每日干货简报
  backup/         # 加密云备份（10MB 上限 + SHA-256 校验）
```

---

## 接口一览（iOS 端 `CloudBridgeClient` 就是照这张表实现的）

所有 `/v1/*` 都要 `Authorization: Bearer <TOKEN>`。

| 方法 | 路径 | 作用 |
| --- | --- | --- |
| `GET` | `/v1/health` | 服务版本、Hermes 探测状态（Gateway / CLI）、服务器时间、运行秒数 |
| `POST` | `/v1/chat` | 对话；`{"stream":true}` 走 SSE，否则返回整段 JSON |
| `POST` | `/v1/tasks` | 提交异步重任务，`202` 返回任务 id |
| `GET` | `/v1/tasks` | 任务列表（新的在前） |
| `GET` | `/v1/tasks/<id>` | 查进度 / 取成品报告（`report` / `markdown` / `html`） |
| `POST` | `/v1/tasks/<id>/cancel` | 取消任务 |
| `GET` | `/v1/briefings?since=<ISO>` | 拉 `since` 之后的新简报 |
| `POST` | `/v1/briefings/trigger` | 立刻触发生成一份简报（异步，`202`） |
| `PUT` | `/v1/backup` | 上传云备份（JSON，≤10MB，落盘前算 SHA-256） |
| `GET` | `/v1/backup/latest` | 取最近一次备份 + 校验和 |

错误一律是 `{"error":{"code":"...","message":"..."}}`：

| 状态 | code | 什么情况 |
| --- | --- | --- |
| `400` | `bad_request` | 请求体不是 JSON / 缺内容 |
| `401` | `unauthorized` | Token 缺失或不对（连续 10 次会锁 IP） |
| `404` | `not_found` | 没有这个接口 / 这个任务 / 这份备份 |
| `405` | `method_not_allowed` | 动词不对 |
| `413` | `payload_too_large` | 备份体超过 10MB |
| `429` | `rate_limited` / `ip_locked` | 60 req/min 超了 / 鉴权失败太多次锁 10 分钟 |
| `500` | `checksum_mismatch` / `internal` | 备份校验和对不上 / 服务端异常 |
| `503` | `backend_unavailable` | Hermes Gateway 与 CLI 都不可用 |

### Hermes 后端的两条路

1. **优先**：本机 OpenAI 兼容 Gateway（默认 `http://127.0.0.1:8642`）；
2. **降级**：Gateway 没开时，安全调用本机 `hermes` CLI 子进程。
   子进程固定 `shell=False`，prompt 走 stdin，不开 shell、不吃命令行注入。

只想用 CLI、不启 Gateway：`sudo ./install.sh --ip 1.2.3.4 --hermes-bin /usr/local/bin/hermes`。

---

## 运维常用命令

```bash
systemctl status  gamemate-bridge --no-pager     # 看状态
journalctl -u gamemate-bridge -n 80 --no-pager -f # 看日志（不会打 Token）
systemctl restart gamemate-bridge                # 重启
systemctl stop    gamemate-bridge                # 停掉

openssl x509 -in /etc/gamemate-bridge/tls.crt -noout -fingerprint -sha256   # 看指纹
sudo python3 /opt/gamemate-bridge/bridge_server.py \
  --config /etc/gamemate-bridge/config.env --check                          # 配置自检

systemctl list-timers gamemate-briefing.timer    # 看下次简报时间
systemctl start gamemate-briefing.service        # 立刻跑一次简报

sudo ./install.sh --ip 1.2.3.4 --force-token     # 换 Token（手机要重新配对）
sudo ./install.sh --ip 1.2.3.4 --force-cert      # 换证书（手机要重新配对！）
```

> **指纹一变，手机必须重新配对。** 因为 App 是「只认这一张证书」的严格 Pinning，
> 证书换了而手机没重新配对，连接会被直接拒绝——这是设计如此，不是 bug。

---

## 安全建议（强烈建议都做）

### 1. 改用密钥登录，并彻底禁用密码登录

```bash
# 在你自己的电脑上（还没密钥就先生成一把）
ssh-keygen -t ed25519 -C gamemate
ssh-copy-id -i ~/.ssh/id_ed25519.pub ubuntu@1.2.3.4

# 先确认能免密登进去，再动 sshd_config，否则会把自己锁在外面
ssh ubuntu@1.2.3.4
sudo sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
sudo sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin prohibit-password/'    /etc/ssh/sshd_config
sudo systemctl restart ssh
```

### 2. 只放行必要的两个端口

公网只开 `8443`（App 用）和你自己的 SSH 端口；SSH 最好在腾讯云防火墙里限制源 IP。
`22` 全公网裸奔是最常见的被爆破入口。

### 3. 凭据只在服务器上

- `/etc/gamemate-bridge/config.env` 权限保持 `600`，`tls.key` 保持 `640`；
- 不要把 `config.env` 贴进聊天窗口、Issue 或截图；
- 这个仓库里**没有任何真实 IP、Token、API Key**，全部是装机时现场生成。

### 4. 证书是自己签的，靠指纹而不是 CA 来信任

App 端做的不是「信任这个 CA」，而是「只信任 DER 字节 SHA-256 等于指纹的这一张叶子证书」，
并且额外核对 `host` 与配对时填的地址一致。任何不匹配都会被立刻 `.cancelAuthenticationChallenge`。
所以这里**不需要也不能**给 `Info.plist` 加 `NSAllowsArbitraryLoads`。

---

## 本机跑测试（不需要服务器）

```bash
python -m unittest discover -s server/hermes-bridge -v
```

会真的起一台 TLS 服务端、走真握手，覆盖证书指纹、鉴权、锁 IP、限频、对话（含 SSE）、
异步任务、简报、备份完整性。`test_bridge.py` 里那张证书是**测试专用的抛弃物**，
SAN 只有 `IP:127.0.0.1`，和任何真实服务器无关。

---

## 常见问题

**Q：`curl -k https://IP:8443/v1/health` 超时？**
A：九成是防火墙。腾讯云控制台的「防火墙」和机器上的 `ufw` 是两套，都要放行 `8443/tcp`。

**Q：App 里「测试连接」提示证书不匹配？**
A：服务器重新生成过证书，或者你手动改过 `tls.crt`。重新 `./install.sh` 拿新指纹，
再在手机上重新粘贴配对串。

**Q：服务起不来，报 `BEARER_TOKEN` 缺失？**
A：`/etc/gamemate-bridge/config.env` 没读到。确认文件存在且权限 `600`，
然后 `journalctl -u gamemate-bridge -n 50 --no-pager` 看具体哪一行。

**Q：Hermes 在另一台机器上？**
A：`--hermes-url http://127.0.0.1:8642` 换成那台机器的地址即可。
跨公网请确保那条链路本身是可信内网（比如腾讯云私有网络），不要把裸 Gateway 暴露到公网。