#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""GameMate Hermes Bridge 的自动化测试（纯标准库 `unittest`，直接在本机跑通）。

    python -m unittest discover -s server/hermes-bridge -v

覆盖范围：
  * 自签 TLS 证书（真的起一个 TLS 服务端，用 `http.client.HTTPSConnection` 走真握手）；
  * Bearer Token 鉴权：正确 / 缺失 / 错误 / 连续失败锁 IP / 成功后清零 / 锁定到期；
  * 按源 IP 滑动窗口限频；
  * `/v1/health`；
  * `/v1/chat`（普通 JSON + SSE 流式，Mock 后端）；
  * 云端异步重任务：提交 / 轮询 / 完成 / 取消 / 报告形状；
  * `/v1/briefings` 拉取与触发；
  * `/v1/backup` 上传 / 下载 / 体积上限 / 校验和完整性；
  * 配置解析、指纹计算、报告归一化等纯函数。

TLS 相关的用例会在运行时用 `openssl` 现生成一张自签证书（SAN 只写
`IP:127.0.0.1` / `localhost`），**仓库里不留任何证书与私钥**；
机器上没有 openssl 时这些用例会被跳过，纯逻辑用例照常全跑。
"""

from __future__ import annotations

import hashlib
import http.client
import json
import os
import re
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import bridge_server as bridge  # noqa: E402
import daily_briefing  # noqa: E402

# --------------------------------------------------------------------------- #
# 测试专用 TLS 材料：运行时用 openssl 现生成，仓库里不留任何证书与私钥
#
# 这里早先内嵌过一张自签证书 + 私钥（只给单测用、SAN 只有 127.0.0.1）。
# 即便它和任何真实服务器无关，把私钥正文直接提交进仓库也是坏习惯：
# 一是公开镜像同步时会被 GitHub 的 secret scanning / push protection 拦下，
# 二是会训练所有人「仓库里放私钥没关系」。现在改成跑测试时现生成：
# 找不到 openssl 就只跳过 TLS 相关用例，纯逻辑用例照常全跑。
# --------------------------------------------------------------------------- #

OPENSSL_ENV_VAR = "OPENSSL_BIN"
#: PATH 之外常见的 openssl 落点（macOS Homebrew / Linux / Windows Git for Windows）
OPENSSL_FALLBACKS = (
    "openssl",
    "/usr/bin/openssl",
    "/usr/local/bin/openssl",
    "/opt/homebrew/bin/openssl",
    "/opt/local/bin/openssl",
    "C:\\Program Files\\Git\\usr\\bin\\openssl.exe",
    "C:\\Program Files\\Git\\ucrt64\\bin\\openssl.exe",
)


def find_openssl() -> str | None:
    """按 `OPENSSL_BIN`，再按 PATH / 常见安装位置找 openssl；找不到返回 None。"""
    candidates = [os.environ.get(OPENSSL_ENV_VAR)]
    candidates.extend(OPENSSL_FALLBACKS)
    for candidate in candidates:
        if not candidate:
            continue
        if os.path.sep in candidate or "/" in candidate or "\\" in candidate:
            if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
                return candidate
            continue
        resolved = shutil.which(candidate)
        if resolved:
            return resolved
    return None


class TestTlsMaterial:
    """一套现生成的自签证书材料（SAN = IP:127.0.0.1 / DNS:localhost，10 年期）。"""

    __slots__ = ("cert_pem", "key_pem", "sha256", "cert_file", "key_file", "openssl")

    def __init__(self, openssl, cert_pem, key_pem, sha256, cert_file, key_file):
        self.openssl = openssl
        self.cert_pem = cert_pem
        self.key_pem = key_pem
        self.sha256 = sha256
        self.cert_file = cert_file
        self.key_file = key_file


def generate_test_tls_material() -> TestTlsMaterial | None:
    """用 openssl 现生成一张 10 年期自签证书；失败返回 None（调用方据此跳过）。"""
    openssl = find_openssl()
    if openssl is None:
        return None

    workdir = tempfile.mkdtemp(prefix="gm-bridge-pki-")
    cert_file = os.path.join(workdir, "tls.crt")
    key_file = os.path.join(workdir, "tls.key")
    argv = [
        openssl,
        "req",
        "-x509",
        "-newkey",
        "rsa:2048",
        "-sha256",
        "-days",
        "3650",
        "-nodes",
        "-keyout",
        key_file,
        "-out",
        cert_file,
        "-subj",
        "/CN=127.0.0.1/O=GameMate Test",
        "-addext",
        "subjectAltName=IP:127.0.0.1,DNS:localhost",
    ]
    try:
        subprocess.run(argv, capture_output=True, timeout=180, check=True, shell=False)
        with open(cert_file, "r", encoding="ascii") as handle:
            cert_pem = handle.read()
        with open(key_file, "r", encoding="ascii") as handle:
            key_pem = handle.read()
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError):
        shutil.rmtree(workdir, ignore_errors=True)
        return None

    if "BEGIN CERTIFICATE" not in cert_pem or "PRIVATE KEY" not in key_pem:
        shutil.rmtree(workdir, ignore_errors=True)
        return None

    der = ssl.PEM_cert_to_DER_cert(cert_pem)
    digest = hashlib.sha256(der).hexdigest()
    if not re.match(r"^[0-9a-f]{64}$", digest):
        shutil.rmtree(workdir, ignore_errors=True)
        return None
    return TestTlsMaterial(openssl, cert_pem, key_pem, digest, cert_file, key_file)


TEST_TLS = generate_test_tls_material()
HAS_OPENSSL = TEST_TLS is not None
TLS_SKIP_REASON = (
    "需要 openssl 现生成自签测试证书（仓库里不留私钥）："
    "装好 openssl，或用 OPENSSL_BIN=<path> 指定它的位置。"
)

#: 测试用 Token（不是任何真实服务器的 Token，install.sh 会现场生成真凭据）
TEST_TOKEN = "0123456789abcdef" * 4

CHAT_REPLY = "云端回复：这是 Mock 后端的答案。"
CHAT_CHUNKS = ["云端", "回复：", "这是 Mock 后端的答案。"]
BRIEFING_MARKDOWN = (
    "今天值得看的三条。\n\n"
    "## 一、开源趋势\n"
    "- 有个项目一天涨了两千星，[项目主页](https://example.com/repo)\n"
    "- 另一条也值得读，[讨论串](https://example.com/thread)\n"
)
TASK_REPORT_JSON = json.dumps(
    {
        "title": "云端调研报告",
        "executiveSummary": "一句话结论：值得做。",
        "comparisonHeaders": ["方案", "成本"],
        "comparisonRows": [["方案甲", "低"], ["方案乙", "中"]],
        "chartSeries": [
            {
                "title": "月成本",
                "unit": "元",
                "bars": [{"label": "甲", "value": 120.0, "note": ""}, {"label": "乙", "value": 300.0, "note": "含税"}],
            }
        ],
        "sections": [{"heading": "背景", "bullets": ["第一点", "第二点"]}],
        "actionItems": ["先做甲"],
        "dataGaps": ["缺真实用户量"],
        "sources": [{"title": "出处", "url": "https://example.com/a", "snippet": "摘要"}],
    },
    ensure_ascii=False,
)


# --------------------------------------------------------------------------- #
# 测试脚手架
# --------------------------------------------------------------------------- #


class FakeClock:
    """可快进的手动时钟，让限频与锁定测试不用真的等 10 分钟。"""

    def __init__(self, now: float = 1_000_000.0) -> None:
        self.now = float(now)
        self._lock = threading.Lock()

    def __call__(self) -> float:
        with self._lock:
            return self.now

    def advance(self, seconds: float) -> None:
        with self._lock:
            self.now += float(seconds)


class MockBackend(bridge.HermesBackend):
    """假 Hermes：不出网、线程安全，记录每次调用方便断言走的是哪条路径。"""

    def __init__(
        self,
        chat_text: str = CHAT_REPLY,
        chunks: list[str] | None = None,
        task_text: str = TASK_REPORT_JSON,
        briefing_text: str = BRIEFING_MARKDOWN,
        gateway: bool = True,
        cli: bool = True,
        delay: float = 0.0,
        fail: bool = False,
    ) -> None:
        super().__init__(gateway_url="http://127.0.0.1:1", cli_bin="/bin/true")
        self.chat_text = chat_text
        self.chunks = list(CHAT_CHUNKS if chunks is None else chunks)
        self.task_text = task_text
        self.briefing_text = briefing_text
        self.gateway = gateway
        self.cli = cli
        self.delay = delay
        self.fail = fail
        self.calls: list[tuple[str, list[dict[str, str]]]] = []
        self._lock = threading.Lock()

    def health(self) -> dict[str, object]:
        mode = "gateway" if self.gateway else ("cli" if self.cli else "unavailable")
        return {"gateway": self.gateway, "cli": self.cli, "mode": mode, "gatewayUrl": self.gateway_url}

    def _record(self, job: str, messages: list[dict[str, str]]) -> None:
        with self._lock:
            self.calls.append((job, messages))

    def jobs(self) -> list[str]:
        with self._lock:
            return [job for job, _ in self.calls]

    def complete(self, messages, job: str = "") -> str:
        self._record(job, messages)
        if self.delay:
            time.sleep(self.delay)
        if self.fail:
            raise bridge._BackendUnavailable("Mock 后端不可用")
        if job == "task":
            return self.task_text
        if job == "briefing":
            return self.briefing_text
        return self.chat_text

    def stream(self, messages, job: str = ""):  # type: ignore[override]
        self._record(job, messages)
        if self.delay:
            time.sleep(self.delay)
        if self.fail:
            raise bridge._BackendUnavailable("Mock 后端不可用")
        for chunk in self.chunks:
            yield chunk


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        probe.bind(("127.0.0.1", 0))
        return int(probe.getsockname()[1])


def write_cert_bundle(directory: str) -> tuple[str, str]:
    """把现生成的测试证书落到指定目录（每次调用都换一份临时副本）。"""
    if TEST_TLS is None:  # pragma: no cover - 调用方都带 skipUnless
        raise unittest.SkipTest(TLS_SKIP_REASON)
    cert_path = os.path.join(directory, "tls.crt")
    key_path = os.path.join(directory, "tls.key")
    with open(cert_path, "w", encoding="ascii") as handle:
        handle.write(TEST_TLS.cert_pem)
    with open(key_path, "w", encoding="ascii") as handle:
        handle.write(TEST_TLS.key_pem)
    return cert_path, key_path


@unittest.skipUnless(HAS_OPENSSL, TLS_SKIP_REASON)
class BridgeServerTestCase(unittest.TestCase):
    """每个用例起一台真的 TLS 服务端，跑完就关。"""

    BACKEND_FACTORY = MockBackend

    def setUp(self) -> None:
        self.tempdir = tempfile.mkdtemp(prefix="gm-bridge-test-")
        self.addCleanup(shutil.rmtree, self.tempdir, ignore_errors=True)

        cert_path, key_path = write_cert_bundle(self.tempdir)
        self.port = free_port()
        self.config = bridge.BridgeConfig(
            host="127.0.0.1",
            port=self.port,
            cert_file=cert_path,
            key_file=key_path,
            token=TEST_TOKEN,
            public_ip="127.0.0.1",
            data_dir=os.path.join(self.tempdir, "data"),
            briefing_dir=os.path.join(self.tempdir, "data", "briefings"),
        )
        self.clock = FakeClock()
        self.backend = self.BACKEND_FACTORY()
        self.gate = bridge.SecurityGate(clock=self.clock)
        self.app = bridge.BridgeApp(
            config=self.config,
            backend=self.backend,
            gate=self.gate,
            started_at=time.monotonic() - 12.0,
        )
        self.server = bridge.create_server(self.config, app=self.app)
        self.thread = threading.Thread(
            target=self.server.serve_forever,
            kwargs={"poll_interval": 0.01},
            daemon=True,
        )
        self.thread.start()
        self.addCleanup(self._stop_server)

        self.tls_context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        self.tls_context.load_verify_locations(cadata=TEST_TLS.cert_pem)
        self.tls_context.check_hostname = True
        self.tls_context.verify_mode = ssl.CERT_REQUIRED

    def _stop_server(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=3.0)

    # -- HTTP 客户端 --------------------------------------------------------

    def request(
        self,
        method: str,
        path: str,
        body: bytes | None = None,
        token: str | None = TEST_TOKEN,
        auth_header: str | None = None,
        content_type: str = "application/json",
        timeout: float = 20.0,
    ) -> tuple[int, dict[str, str], bytes]:
        connection = http.client.HTTPSConnection(
            "127.0.0.1", self.port, context=self.tls_context, timeout=timeout
        )
        headers: dict[str, str] = {}
        if auth_header is not None:
            headers["Authorization"] = auth_header
        elif token is not None:
            headers["Authorization"] = "Bearer " + token
        if body is not None:
            headers["Content-Type"] = content_type
            headers["Content-Length"] = str(len(body))
        try:
            connection.request(method, path, body=body, headers=headers)
            response = connection.getresponse()
            payload = response.read()
            return response.status, {k.lower(): v for k, v in response.getheaders()}, payload
        finally:
            connection.close()

    def request_json(self, method: str, path: str, payload=None, **kwargs):
        body = None if payload is None else json.dumps(payload, ensure_ascii=False).encode("utf-8")
        status, headers, raw = self.request(method, path, body=body, **kwargs)
        parsed = None
        if raw:
            try:
                parsed = json.loads(raw.decode("utf-8"))
            except ValueError:
                parsed = None
        return status, headers, parsed

    # -- 断言小工具 ---------------------------------------------------------

    def assert_unauthorized(self, status: int, payload) -> None:
        self.assertEqual(status, 401, payload)
        self.assertEqual(payload["error"]["code"], "unauthorized")


# --------------------------------------------------------------------------- #
# 1. TLS + /v1/health
# --------------------------------------------------------------------------- #


class TLSAndHealthTests(BridgeServerTestCase):
    def test_cert_fingerprint_matches_expected_sha256(self) -> None:
        fingerprint = bridge.cert_fingerprint_sha256(self.config.cert_file)
        self.assertEqual(fingerprint, TEST_TLS.sha256)
        self.assertRegex(fingerprint, r"^[0-9a-f]{64}$")

    def test_server_requires_tls_1_2_or_newer(self) -> None:
        context = self.server.socket.context
        self.assertEqual(context.minimum_version, ssl.TLSVersion.TLSv1_2)

    def test_https_health_over_self_signed_cert(self) -> None:
        status, headers, payload = self.request_json("GET", "/v1/health")
        self.assertEqual(status, 200)
        self.assertEqual(payload["service"], "gamemate-hermes-bridge")
        self.assertEqual(payload["version"], bridge.VERSION)
        self.assertEqual(payload["protocolVersion"], bridge.PROTOCOL_VERSION)
        self.assertEqual(payload["publicIp"], "127.0.0.1")
        self.assertEqual(payload["port"], self.port)
        self.assertIn("content-type", headers)
        self.assertIn("json", headers["content-type"])

    def test_health_reports_hermes_probe_and_uptime(self) -> None:
        _, _, payload = self.request_json("GET", "/v1/health")
        self.assertEqual(payload["hermes"]["mode"], "gateway")
        self.assertTrue(payload["hermes"]["gateway"])
        self.assertGreaterEqual(payload["uptimeSeconds"], 10)
        self.assertIsNotNone(bridge.parse_iso(payload["serverTime"]))
        self.assertEqual(payload["limits"]["rateLimitPerMinute"], 60)
        self.assertEqual(payload["limits"]["authFailLimit"], 10)
        self.assertEqual(payload["limits"]["maxBackupBytes"], bridge.MAX_BACKUP_BYTES)

    def test_health_rejects_wrong_http_method(self) -> None:
        status, headers, payload = self.request_json("POST", "/v1/health", payload={})
        self.assertEqual(status, 405)
        self.assertEqual(payload["error"]["code"], "method_not_allowed")
        self.assertIn("GET", headers.get("allow", ""))

    def test_plain_http_to_tls_port_cannot_talk(self) -> None:
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5.0)
        try:
            connection.request("GET", "/v1/health")
            response = connection.getresponse()
            response.read()
            self.fail("明文 HTTP 不该在 TLS 端口上拿到正常响应")
        except Exception:  # noqa: BLE001 - 握手失败就是我们要的结果
            pass
        finally:
            connection.close()

    def test_unknown_route_returns_404(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/nope")
        self.assertEqual(status, 404)
        self.assertEqual(payload["error"]["code"], "not_found")

    def test_no_store_cache_control_on_responses(self) -> None:
        _, headers, _ = self.request("GET", "/v1/health")
        self.assertEqual(headers.get("cache-control"), "no-store")


# --------------------------------------------------------------------------- #
# 2. Bearer Token 鉴权 + 连续失败锁 IP
# --------------------------------------------------------------------------- #


class AuthTests(BridgeServerTestCase):
    def test_valid_token_is_accepted(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/health")
        self.assertEqual(status, 200, payload)

    def test_missing_token_is_rejected(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/health", token=None)
        self.assert_unauthorized(status, payload)

    def test_wrong_token_is_rejected(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/health", token="f" * 64)
        self.assert_unauthorized(status, payload)

    def test_token_is_not_echoed_back_anywhere(self) -> None:
        _, _, raw = self.request("GET", "/v1/health")
        self.assertNotIn(TEST_TOKEN.encode("utf-8"), raw)
        _, _, denied = self.request("GET", "/v1/health", token=None)
        self.assertNotIn(TEST_TOKEN.encode("utf-8"), denied)

    def test_malformed_authorization_headers_are_rejected(self) -> None:
        for header in ("", "Bearer", "Bearer ", "Basic " + TEST_TOKEN, TEST_TOKEN, "bearerX " + TEST_TOKEN):
            with self.subTest(header=header):
                self.gate.reset()
                status, _, payload = self.request_json("GET", "/v1/health", token=None, auth_header=header)
                self.assert_unauthorized(status, payload)

    def test_lowercase_bearer_scheme_is_accepted(self) -> None:
        status, _, _ = self.request("GET", "/v1/health", auth_header="bearer " + TEST_TOKEN)
        self.assertEqual(status, 200)

    def test_ten_consecutive_failures_lock_the_ip(self) -> None:
        for _ in range(bridge.AUTH_FAIL_LIMIT):
            status, _, _ = self.request("GET", "/v1/health", token=None)
            self.assertEqual(status, 401)
        # 锁上之后，即使给对 Token 也进不来
        status, headers, payload = self.request_json("GET", "/v1/health")
        self.assertEqual(status, 429)
        self.assertEqual(payload["error"]["code"], "ip_locked")
        self.assertGreaterEqual(int(headers.get("retry-after", "0")), 1)

    def test_success_resets_the_failure_streak(self) -> None:
        for _ in range(bridge.AUTH_FAIL_LIMIT - 1):
            status, _, _ = self.request("GET", "/v1/health", token=None)
            self.assertEqual(status, 401)
        status, _, _ = self.request("GET", "/v1/health")
        self.assertEqual(status, 200)
        self.assertEqual(self.gate.failure_count("127.0.0.1"), 0)
        for _ in range(bridge.AUTH_FAIL_LIMIT - 1):
            status, _, _ = self.request("GET", "/v1/health", token=None)
            self.assertEqual(status, 401)

    def test_lock_expires_after_the_window(self) -> None:
        for _ in range(bridge.AUTH_FAIL_LIMIT):
            self.request("GET", "/v1/health", token=None)
        status, _, payload = self.request_json("GET", "/v1/health")
        self.assertEqual(status, 429, payload)
        self.clock.advance(bridge.AUTH_LOCK_SECONDS + 1)
        status, _, payload = self.request_json("GET", "/v1/health")
        self.assertEqual(status, 200, payload)

    def test_rate_limit_blocks_after_configured_requests(self) -> None:
        self.gate.rate_limit = 4
        self.gate.reset()
        for _ in range(4):
            status, _, _ = self.request("GET", "/v1/health")
            self.assertEqual(status, 200)
        status, headers, payload = self.request_json("GET", "/v1/health")
        self.assertEqual(status, 429)
        self.assertEqual(payload["error"]["code"], "rate_limited")
        self.assertEqual(headers.get("retry-after"), "60")

    def test_rate_limit_window_slides(self) -> None:
        self.gate.rate_limit = 2
        self.gate.reset()
        self.assertEqual(self.request("GET", "/v1/health")[0], 200)
        self.assertEqual(self.request("GET", "/v1/health")[0], 200)
        self.assertEqual(self.request("GET", "/v1/health")[0], 429)
        self.clock.advance(bridge.RATE_WINDOW_SECONDS + 1)
        self.assertEqual(self.request("GET", "/v1/health")[0], 200)

    def test_verify_bearer_helper(self) -> None:
        self.assertTrue(bridge.verify_bearer("Bearer " + TEST_TOKEN, TEST_TOKEN))
        self.assertTrue(bridge.verify_bearer("bearer " + TEST_TOKEN, TEST_TOKEN))
        self.assertFalse(bridge.verify_bearer("Bearer wrong", TEST_TOKEN))
        self.assertFalse(bridge.verify_bearer(None, TEST_TOKEN))
        self.assertFalse(bridge.verify_bearer("Bearer " + TEST_TOKEN, ""))

    def test_health_does_not_leak_token_in_limits(self) -> None:
        _, _, payload = self.request_json("GET", "/v1/health")
        self.assertNotIn(TEST_TOKEN, json.dumps(payload))


# --------------------------------------------------------------------------- #
# 3. /v1/chat（Mock 后端，普通 JSON + SSE）
# --------------------------------------------------------------------------- #


class ChatTests(BridgeServerTestCase):
    def test_plain_json_chat_returns_text(self) -> None:
        status, _, payload = self.request_json(
            "POST",
            "/v1/chat",
            payload={"messages": [{"role": "user", "content": "你好"}]},
        )
        self.assertEqual(status, 200, payload)
        self.assertEqual(payload["text"], CHAT_REPLY)
        self.assertIsNotNone(bridge.parse_iso(payload["servedAt"]))
        self.assertIn("chat", self.backend.jobs())

    def test_chat_accepts_single_prompt_field(self) -> None:
        status, _, payload = self.request_json("POST", "/v1/chat", payload={"prompt": "一句话"})
        self.assertEqual(status, 200, payload)
        self.assertEqual(payload["text"], CHAT_REPLY)

    def test_chat_rejects_empty_body(self) -> None:
        status, _, payload = self.request_json("POST", "/v1/chat", payload={})
        self.assertEqual(status, 400)
        self.assertEqual(payload["error"]["code"], "bad_request")

    def test_chat_rejects_non_json_body(self) -> None:
        status, _, raw = self.request("POST", "/v1/chat", body=b"not-json", content_type="text/plain")
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(raw.decode("utf-8"))["error"]["code"], "bad_request")

    def test_chat_stream_returns_sse_events(self) -> None:
        status, headers, raw = self.request(
            "POST",
            "/v1/chat",
            body=json.dumps(
                {"messages": [{"role": "user", "content": "流式"}], "stream": True}
            ).encode("utf-8"),
        )
        self.assertEqual(status, 200)
        self.assertIn("text/event-stream", headers.get("content-type", ""))
        text = raw.decode("utf-8")
        self.assertTrue(text.rstrip().endswith("data: [DONE]"))
        deltas: list[str] = []
        for line in text.splitlines():
            if not line.startswith("data: "):
                continue
            payload = line[6:].strip()
            if payload == "[DONE]":
                continue
            deltas.append(json.loads(payload)["delta"])
        self.assertEqual("".join(deltas), CHAT_REPLY)

    def test_chat_stream_reports_backend_failure_as_event(self) -> None:
        self.backend.fail = True
        status, _, raw = self.request(
            "POST",
            "/v1/chat",
            body=json.dumps({"messages": [{"role": "user", "content": "x"}], "stream": True}).encode(
                "utf-8"
            ),
        )
        self.assertEqual(status, 200)
        text = raw.decode("utf-8")
        self.assertIn("backend_unavailable", text)

    def test_plain_chat_reports_backend_failure_as_503(self) -> None:
        self.backend.fail = True
        status, _, payload = self.request_json(
            "POST", "/v1/chat", payload={"messages": [{"role": "user", "content": "x"}]}
        )
        self.assertEqual(status, 503)
        self.assertEqual(payload["error"]["code"], "backend_unavailable")

    def test_chat_requires_auth(self) -> None:
        status, _, payload = self.request_json(
            "POST", "/v1/chat", payload={"prompt": "x"}, token=None
        )
        self.assert_unauthorized(status, payload)


# --------------------------------------------------------------------------- #
# 4. 云端异步重任务
# --------------------------------------------------------------------------- #


class TaskTests(BridgeServerTestCase):
    def _submit(self, goal: str = "调研一下云端方案") -> dict:
        status, _, payload = self.request_json("POST", "/v1/tasks", payload={"goal": goal})
        self.assertEqual(status, 202, payload)
        return payload

    def test_submit_task_returns_id_and_queued_status(self) -> None:
        payload = self._submit()
        self.assertTrue(payload["id"])
        self.assertEqual(payload["status"], bridge.TASK_QUEUED)
        self.assertEqual(payload["goal"], "调研一下云端方案")
        self.assertIsNotNone(bridge.parse_iso(payload["createdAt"]))

    def test_submit_task_rejects_empty_goal(self) -> None:
        status, _, payload = self.request_json("POST", "/v1/tasks", payload={"goal": "   "})
        self.assertEqual(status, 400)
        self.assertEqual(payload["error"]["code"], "bad_request")

    def test_task_polls_until_succeeded_with_report(self) -> None:
        task = self._submit()
        self.assertTrue(self.app.tasks.wait_idle(10.0))
        status, _, payload = self.request_json("GET", "/v1/tasks/" + task["id"])
        self.assertEqual(status, 200, payload)
        self.assertEqual(payload["status"], bridge.TASK_SUCCEEDED)
        self.assertEqual(payload["progress"], 1.0)
        self.assertIsNotNone(bridge.parse_iso(payload["finishedAt"]))
        self.assertEqual(payload["report"]["title"], "云端调研报告")
        self.assertEqual(payload["report"]["comparisonHeaders"], ["方案", "成本"])
        self.assertIn("# 云端调研报告", payload["markdown"])
        self.assertIn("<!DOCTYPE html>", payload["html"])

    def test_task_report_shape_matches_ios_payload(self) -> None:
        task = self._submit()
        self.assertTrue(self.app.tasks.wait_idle(10.0))
        _, _, payload = self.request_json("GET", "/v1/tasks/" + task["id"])
        report = payload["report"]
        expected = {
            "title",
            "executiveSummary",
            "comparisonHeaders",
            "comparisonRows",
            "chartSeries",
            "sections",
            "actionItems",
            "dataGaps",
            "sources",
            "generatedAt",
        }
        self.assertEqual(set(report.keys()), expected)
        self.assertEqual(set(report["sources"][0].keys()), {"title", "url", "domain", "snippet"})
        self.assertEqual(report["sources"][0]["domain"], "example.com")
        self.assertEqual(set(report["chartSeries"][0].keys()), {"title", "unit", "bars"})
        self.assertEqual(set(report["sections"][0].keys()), {"heading", "bullets"})
        self.assertRegex(report["generatedAt"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")

    def test_task_get_unknown_id_returns_404(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/tasks/does-not-exist")
        self.assertEqual(status, 404)
        self.assertEqual(payload["error"]["code"], "not_found")

    def test_task_list_contains_submitted_tasks(self) -> None:
        first = self._submit("任务一")
        second = self._submit("任务二")
        status, _, payload = self.request_json("GET", "/v1/tasks")
        self.assertEqual(status, 200)
        ids = {item["id"] for item in payload["tasks"]}
        self.assertEqual(ids, {first["id"], second["id"]})

    def test_task_can_be_cancelled(self) -> None:
        self.backend.delay = 0.4
        task = self._submit("长任务")
        status, _, payload = self.request_json("POST", "/v1/tasks/%s/cancel" % task["id"])
        self.assertEqual(status, 200, payload)
        self.assertEqual(payload["status"], bridge.TASK_CANCELLED)
        self.assertTrue(self.app.tasks.wait_idle(10.0))
        _, _, after = self.request_json("GET", "/v1/tasks/" + task["id"])
        self.assertEqual(after["status"], bridge.TASK_CANCELLED)
        self.assertIsNone(after["report"])

    def test_task_cancel_unknown_id_returns_404(self) -> None:
        status, _, payload = self.request_json("POST", "/v1/tasks/nope/cancel")
        self.assertEqual(status, 404)

    def test_task_failure_is_reported_not_swallowed(self) -> None:
        self.backend.fail = True
        task = self._submit("会失败的任务")
        self.assertTrue(self.app.tasks.wait_idle(10.0))
        _, _, payload = self.request_json("GET", "/v1/tasks/" + task["id"])
        self.assertEqual(payload["status"], bridge.TASK_FAILED)
        self.assertTrue(payload["errorNote"])

    def test_tasks_survive_a_restart(self) -> None:
        task = self._submit("重启后还在")
        self.assertTrue(self.app.tasks.wait_idle(10.0))
        reloaded = bridge.TaskQueue(self.config.tasks_dir, lambda goal, progress: {})
        record = reloaded.get(task["id"])
        self.assertIsNotNone(record)
        self.assertEqual(record["goal"], "重启后还在")

    def test_running_task_is_requeued_after_restart(self) -> None:
        task = self._submit("半路被杀")
        self.assertTrue(self.app.tasks.wait_idle(10.0))
        path = os.path.join(self.config.tasks_dir, task["id"] + ".json")
        with open(path, "r", encoding="utf-8") as handle:
            record = json.load(handle)
        record["status"] = bridge.TASK_RUNNING
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(record, handle, ensure_ascii=False)
        reloaded = bridge.TaskQueue(self.config.tasks_dir, lambda goal, progress: {})
        self.assertEqual(reloaded.get(task["id"])["status"], bridge.TASK_QUEUED)


# --------------------------------------------------------------------------- #
# 5. 简报
# --------------------------------------------------------------------------- #


class BriefingTests(BridgeServerTestCase):
    def _wait_for_briefing(self, timeout: float = 5.0) -> bool:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if self.app.briefings.list():
                return True
            time.sleep(0.02)
        return False

    def test_briefings_endpoint_is_empty_at_first(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/briefings")
        self.assertEqual(status, 200)
        self.assertEqual(payload["items"], [])
        self.assertIsNotNone(bridge.parse_iso(payload["serverTime"]))

    def test_briefings_can_be_pulled_after_being_written(self) -> None:
        self.app.briefings.write(
            {
                "topicTitle": "GitHub 涨星",
                "summaryLine": "今天涨得最猛的是这三个。",
                "markdownBody": BRIEFING_MARKDOWN,
                "sources": [{"title": "出处", "url": "https://example.com/repo"}],
            }
        )
        status, _, payload = self.request_json("GET", "/v1/briefings")
        self.assertEqual(status, 200)
        self.assertEqual(len(payload["items"]), 1)
        item = payload["items"][0]
        self.assertEqual(item["topicTitle"], "GitHub 涨星")
        self.assertEqual(item["sources"][0]["domain"], "example.com")
        self.assertIsNotNone(bridge.parse_iso(item["generatedAt"]))

    def test_briefings_since_filter_only_returns_newer(self) -> None:
        old = self.app.briefings.write(
            {"topicTitle": "旧简报", "generatedAt": "2026-01-01T00:00:00Z", "markdownBody": "旧"}
        )
        new = self.app.briefings.write(
            {"topicTitle": "新简报", "generatedAt": "2026-06-01T00:00:00Z", "markdownBody": "新"}
        )
        _, _, payload = self.request_json("GET", "/v1/briefings?since=2026-03-01T00:00:00Z")
        titles = [item["topicTitle"] for item in payload["items"]]
        self.assertEqual(titles, ["新简报"])
        self.assertNotIn(old["id"], [item["id"] for item in payload["items"]])
        self.assertIn(new["id"], [item["id"] for item in payload["items"]])

    def test_trigger_briefing_generates_and_stores(self) -> None:
        status, _, payload = self.request_json(
            "POST", "/v1/briefings/trigger", payload={"topic": "AI 编程要闻"}
        )
        self.assertEqual(status, 202, payload)
        self.assertTrue(payload["accepted"])
        self.assertTrue(self._wait_for_briefing())
        _, _, listing = self.request_json("GET", "/v1/briefings")
        stored = listing["items"][0]
        self.assertEqual(stored["topicTitle"], "AI 编程要闻")
        self.assertIn("今天值得看的三条", stored["markdownBody"])
        self.assertEqual(len(stored["sources"]), 2)

    def test_briefings_require_auth(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/briefings", token=None)
        self.assert_unauthorized(status, payload)

    def test_latest_timestamp_tracks_last_briefing(self) -> None:
        self.assertIsNone(self.app.briefings.latest_timestamp())
        self.app.briefings.write({"topicTitle": "第一条", "generatedAt": "2026-02-02T00:00:00Z"})
        self.assertEqual(self.app.briefings.latest_timestamp(), "2026-02-02T00:00:00Z")


# --------------------------------------------------------------------------- #
# 6. 加密云备份
# --------------------------------------------------------------------------- #


class BackupTests(BridgeServerTestCase):
    PAYLOAD = {
        "version": 1,
        "items": {"rules": [{"id": "r1", "title": "先做最重要的"}], "topics": ["AI 编程"]},
    }

    def _put(self, payload=None) -> tuple[int, dict, bytes]:
        body = json.dumps(self.PAYLOAD if payload is None else payload, ensure_ascii=False).encode("utf-8")
        status, _, raw = self.request("PUT", "/v1/backup", body=body)
        return status, json.loads(raw.decode("utf-8")) if raw else {}, raw

    def test_backup_latest_is_404_before_any_upload(self) -> None:
        status, _, payload = self.request_json("GET", "/v1/backup/latest")
        self.assertEqual(status, 404)
        self.assertEqual(payload["error"]["code"], "not_found")

    def test_backup_upload_then_download_round_trip(self) -> None:
        status, meta, _ = self._put()
        self.assertEqual(status, 200)
        self.assertTrue(meta["stored"])
        self.assertGreater(meta["size"], 0)
        self.assertRegex(meta["sha256"], r"^[0-9a-f]{64}$")

        status, _, latest = self.request_json("GET", "/v1/backup/latest")
        self.assertEqual(status, 200)
        self.assertEqual(latest["payload"], self.PAYLOAD)
        self.assertEqual(latest["sha256"], meta["sha256"])
        self.assertEqual(latest["size"], meta["size"])

    def test_backup_checksum_matches_body_bytes(self) -> None:
        body = json.dumps(self.PAYLOAD, ensure_ascii=False).encode("utf-8")
        _, meta, _ = self._put()
        self.assertEqual(meta["sha256"], bridge.sha256_hex(body))

    def test_backup_rejects_non_json(self) -> None:
        status, _, raw = self.request("PUT", "/v1/backup", body=b"<html>nope</html>")
        self.assertEqual(status, 400)
        self.assertEqual(json.loads(raw.decode("utf-8"))["error"]["code"], "bad_request")

    def test_backup_rejects_oversize_payload(self) -> None:
        self.config.max_backup_bytes = 256
        self.app.backups.max_bytes = 256
        big = {"blob": "x" * 512}
        status, _, raw = self.request(
            "PUT", "/v1/backup", body=json.dumps(big).encode("utf-8")
        )
        self.assertEqual(status, 413)
        self.assertEqual(json.loads(raw.decode("utf-8"))["error"]["code"], "payload_too_large")

    def test_backup_detects_tampered_file(self) -> None:
        self._put()
        path = self.app.backups.payload_path
        with open(path, "wb") as handle:
            handle.write(b'{"version":1,"items":{}}')
        status, _, payload = self.request_json("GET", "/v1/backup/latest")
        self.assertEqual(status, 500)
        self.assertEqual(payload["error"]["code"], "checksum_mismatch")

    def test_backup_overwrite_keeps_latest(self) -> None:
        self._put({"version": 1, "items": {"a": 1}})
        self._put({"version": 2, "items": {"b": 2}})
        _, _, latest = self.request_json("GET", "/v1/backup/latest")
        self.assertEqual(latest["payload"]["version"], 2)

    def test_backup_requires_auth(self) -> None:
        body = json.dumps(self.PAYLOAD).encode("utf-8")
        status, _, raw = self.request("PUT", "/v1/backup", body=body, token=None)
        self.assertEqual(status, 401)
        self.assertEqual(json.loads(raw.decode("utf-8"))["error"]["code"], "unauthorized")


# --------------------------------------------------------------------------- #
# 7. 纯函数：配置 / 报告归一化 / 简报脚本
# --------------------------------------------------------------------------- #


class ConfigTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tempdir = tempfile.mkdtemp(prefix="gm-bridge-conf-")
        self.addCleanup(shutil.rmtree, self.tempdir, ignore_errors=True)

    def test_env_file_is_parsed(self) -> None:
        path = os.path.join(self.tempdir, "config.env")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("# 注释\nBRIDGE_PORT=9443\nHERMES_URL=http://127.0.0.1:9999\nQUOTED=\"value\"\n")
        values = bridge.read_env_file(path)
        self.assertEqual(values["BRIDGE_PORT"], "9443")
        self.assertEqual(values["HERMES_URL"], "http://127.0.0.1:9999")
        self.assertEqual(values["QUOTED"], "value")
        self.assertNotIn("注释", values)

    def test_missing_env_file_is_not_fatal(self) -> None:
        self.assertEqual(bridge.read_env_file(os.path.join(self.tempdir, "nope.env")), {})

    def test_environment_overrides_file(self) -> None:
        path = os.path.join(self.tempdir, "config.env")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("BRIDGE_PORT=9443\nBRIDGE_TOKEN=file-token-0123456789\n")
        config = bridge.load_config(path, env={"BRIDGE_PORT": "7777"})
        self.assertEqual(config.port, 7777)
        self.assertEqual(config.token, "file-token-0123456789")

    def test_defaults_are_sane(self) -> None:
        config = bridge.load_config(os.path.join(self.tempdir, "absent.env"), env={})
        self.assertEqual(config.port, bridge.DEFAULT_PORT)
        self.assertEqual(config.hermes_url, bridge.DEFAULT_HERMES_URL)
        self.assertEqual(config.token, "")
        self.assertEqual(config.rate_limit_per_minute, bridge.RATE_LIMIT_PER_MINUTE)

    def test_validate_config_reports_missing_pieces(self) -> None:
        config = bridge.BridgeConfig(token="", cert_file="", key_file="", port=0)
        problems = bridge.validate_config(config)
        self.assertTrue(any("BEARER_TOKEN" in item for item in problems))
        self.assertTrue(any("证书" in item for item in problems))
        self.assertTrue(any("私钥" in item for item in problems))
        self.assertTrue(any("端口" in item for item in problems))

    @unittest.skipUnless(HAS_OPENSSL, TLS_SKIP_REASON)
    def test_validate_config_accepts_complete_setup(self) -> None:
        _, key_path = write_cert_bundle(self.tempdir)
        cert_path = os.path.join(self.tempdir, "tls.crt")
        config = bridge.BridgeConfig(
            token=TEST_TOKEN, cert_file=cert_path, key_file=key_path, port=8443
        )
        self.assertEqual(bridge.validate_config(config), [])

    def test_derived_directories(self) -> None:
        config = bridge.BridgeConfig(data_dir="/var/lib/gamemate-bridge")
        self.assertEqual(config.tasks_dir, os.path.join("/var/lib/gamemate-bridge", "tasks"))
        self.assertEqual(config.backup_dir, os.path.join("/var/lib/gamemate-bridge", "backup"))
        self.assertEqual(config.resolved_briefing_dir, os.path.join("/var/lib/gamemate-bridge", "briefings"))

    def test_iso_helpers_round_trip(self) -> None:
        moment = bridge.utc_now()
        rendered = bridge.iso(moment)
        self.assertTrue(bridge._ISO_RE.match(rendered))
        parsed = bridge.parse_iso(rendered)
        self.assertIsNotNone(parsed)
        self.assertEqual(parsed.replace(microsecond=0), moment.replace(microsecond=0))
        self.assertIsNone(bridge.parse_iso("not-a-date"))
        self.assertIsNone(bridge.parse_iso(""))


class ReportNormalizationTests(unittest.TestCase):
    def test_full_json_report_is_kept(self) -> None:
        report = bridge.normalize_report(TASK_REPORT_JSON, "目标")
        self.assertEqual(report["title"], "云端调研报告")
        self.assertEqual(report["sources"][0]["domain"], "example.com")
        self.assertEqual(len(report["chartSeries"][0]["bars"]), 2)

    def test_plain_text_becomes_a_section(self) -> None:
        report = bridge.normalize_report("第一段结论。\n\n第二段细节。", "目标")
        self.assertEqual(report["title"], "目标")
        self.assertEqual(report["executiveSummary"], "第一段结论。")
        self.assertEqual(report["sections"][0]["heading"], "调研正文")

    def test_empty_reply_yields_blank_report(self) -> None:
        report = bridge.normalize_report("", "目标")
        self.assertEqual(report["title"], "目标")
        self.assertEqual(report["sections"], [])

    def test_bad_json_falls_back_to_text(self) -> None:
        report = bridge.normalize_report("{不是合法 JSON", "目标")
        self.assertIn("不是合法 JSON", report["executiveSummary"])

    def test_markdown_rendering_contains_core_parts(self) -> None:
        markdown = bridge.report_to_markdown(bridge.normalize_report(TASK_REPORT_JSON, "目标"))
        self.assertIn("# 云端调研报告", markdown)
        self.assertIn("| 方案 | 成本 |", markdown)
        self.assertIn("## 背景", markdown)
        self.assertIn("## 可以立刻做的事", markdown)
        self.assertIn("## 来源", markdown)

    def test_html_report_is_self_contained_and_escaped(self) -> None:
        report = bridge.normalize_report(TASK_REPORT_JSON, "目标")
        report["executiveSummary"] = '<script>alert("x")</script>'
        html = bridge.build_report_html(report)
        self.assertIn("<!DOCTYPE html>", html)
        self.assertIn("&lt;script&gt;", html)
        self.assertNotIn("<script>alert", html)

    def test_sources_are_deduplicated(self) -> None:
        sources = bridge._normalize_sources(
            [
                {"title": "A", "url": "https://a.example/x"},
                {"title": "A again", "url": "https://a.example/x"},
                {"title": "B", "url": "https://b.example/y"},
            ]
        )
        self.assertEqual(len(sources), 2)

    def test_source_domain_helper(self) -> None:
        self.assertEqual(bridge.source_domain("https://Sub.Example.COM/path"), "sub.example.com")
        self.assertEqual(bridge.source_domain("not a url"), "")


class BriefingScriptTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tempdir = tempfile.mkdtemp(prefix="gm-bridge-daily-")
        self.addCleanup(shutil.rmtree, self.tempdir, ignore_errors=True)

    def test_resolved_topics_dedupes_and_trims(self) -> None:
        topics = daily_briefing.resolved_topics(["  AI  ", "ai", "", "GitHub", "GitHub "])
        self.assertEqual(topics, ["AI", "GitHub"])

    def test_resolved_topics_defaults(self) -> None:
        self.assertEqual(daily_briefing.resolved_topics(None), list(daily_briefing.DEFAULT_TOPICS))
        self.assertEqual(daily_briefing.resolved_topics([]), list(daily_briefing.DEFAULT_TOPICS))

    def test_resolved_topics_is_capped(self) -> None:
        topics = daily_briefing.resolved_topics(["主题%d" % index for index in range(20)])
        self.assertEqual(len(topics), daily_briefing.MAX_TOPICS)

    def test_generate_writes_briefing_files(self) -> None:
        config = bridge.BridgeConfig(
            token=TEST_TOKEN,
            data_dir=self.tempdir,
            briefing_dir=os.path.join(self.tempdir, "briefings"),
            hermes_url="http://127.0.0.1:1",
        )
        backend = MockBackend()
        original = bridge.HermesBackend

        # 用 Mock 顶掉真实后端，避免 daily_briefing 里自建的那个去碰网络
        bridge.HermesBackend = lambda *a, **k: backend  # type: ignore[assignment]
        try:
            written = daily_briefing.generate(config, ["AI 编程"])
        finally:
            bridge.HermesBackend = original  # type: ignore[assignment]

        self.assertEqual(written, 1)
        items = bridge.BriefingStore(os.path.join(self.tempdir, "briefings")).list()
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["topicTitle"], "AI 编程")
        self.assertIn("今天值得看的三条", items[0]["markdownBody"])

    def test_generate_returns_zero_when_backend_fails(self) -> None:
        config = bridge.BridgeConfig(
            token=TEST_TOKEN,
            data_dir=self.tempdir,
            briefing_dir=os.path.join(self.tempdir, "briefings"),
        )
        original = bridge.HermesBackend
        bridge.HermesBackend = lambda *a, **k: MockBackend(fail=True)  # type: ignore[assignment]
        try:
            written = daily_briefing.generate(config, ["AI 编程"], dry_run=True)
        finally:
            bridge.HermesBackend = original  # type: ignore[assignment]
        self.assertEqual(written, 0)

    def test_first_sentence_limits_length(self) -> None:
        sentence = bridge.first_sentence("# 标题\n\n这一句就是摘要。后面还有很多内容。", limit=12)
        self.assertTrue(sentence.endswith("。"))
        self.assertLessEqual(len(sentence), 13)

    def test_extract_markdown_sources(self) -> None:
        sources = bridge.extract_markdown_sources(BRIEFING_MARKDOWN)
        self.assertEqual(len(sources), 2)
        self.assertEqual(sources[0]["domain"], "example.com")


class LateBindingTests(unittest.TestCase):
    """`create_server` 的错误分支（配置不全时不能悄悄起一个裸 HTTP 服务）。"""

    def test_create_server_rejects_incomplete_config(self) -> None:
        config = bridge.BridgeConfig(token="", cert_file="", key_file="", port=8443)
        with self.assertRaises(RuntimeError):
            bridge.create_server(config)

    @unittest.skipUnless(HAS_OPENSSL, TLS_SKIP_REASON)
    def test_print_fingerprint_cli(self) -> None:
        tempdir = tempfile.mkdtemp(prefix="gm-bridge-fp-")
        self.addCleanup(shutil.rmtree, tempdir, ignore_errors=True)
        cert_path, _ = write_cert_bundle(tempdir)
        self.assertEqual(bridge.main(["--print-fingerprint", cert_path]), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)