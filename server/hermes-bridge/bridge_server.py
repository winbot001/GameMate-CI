#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""GameMate Hermes Bridge —— 腾讯云 Ubuntu 24.04 上单文件跑起来的 TLS 网关。

设计约束（与 iOS 端 `CloudBridgeClient` / `PinnedHTTPSessionDelegate` 严格对齐）：

  * **纯标准库**，零 pip 依赖，单文件可审；
  * **强制 TLS 1.2+**；证书是带 ``subjectAltName = IP:<公网 IP>`` 的自签证书
    （iOS Security 框架对「用 IP 直连」的证书硬性要求 SAN，缺了会直接握手失败）；
  * 所有 ``/v1/*`` 端点都要求 ``Authorization: Bearer <TOKEN>``，
    用 :func:`hmac.compare_digest` 恒定时间比对；
  * 按源 IP 滑动窗口限频（默认 60 req/min）+ 连续鉴权失败锁定（默认 10 次锁 10 分钟）；
  * 不把 Token 明文写进任何日志或响应体。

REST + SSE 协议见下方 ``BridgeApp`` 的 ``handle`` 路由表。
"""

from __future__ import annotations

import argparse
import base64
import dataclasses
import datetime as _dt
import hashlib
import hmac
import json
import os
import queue
import re
import shlex
import shutil
import ssl
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable, Iterable

VERSION = "4.0.0"
PROTOCOL_VERSION = 1

DEFAULT_PORT = 8443
DEFAULT_HERMES_URL = "http://127.0.0.1:8642"
DEFAULT_HERMES_BIN = "hermes"
DEFAULT_DATA_DIR = "/var/lib/gamemate-bridge"
DEFAULT_CONFIG_FILE = "/etc/gamemate-bridge/config.env"

RATE_LIMIT_PER_MINUTE = 60
RATE_WINDOW_SECONDS = 60.0
AUTH_FAIL_LIMIT = 10
AUTH_LOCK_SECONDS = 600.0
MAX_BACKUP_BYTES = 10 * 1024 * 1024
MAX_CHAT_BODY_BYTES = 256 * 1024
CHAT_TIMEOUT_SECONDS = 180.0
TASK_TIMEOUT_SECONDS = 900.0

_ISO_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})$")


# --------------------------------------------------------------------------- #
# 时间与序列化小工具
# --------------------------------------------------------------------------- #


def utc_now() -> _dt.datetime:
    return _dt.datetime.now(_dt.timezone.utc)


def utc_now_iso() -> str:
    return iso(utc_now())


def iso(moment: _dt.datetime) -> str:
    """统一成 `2026-01-02T03:04:05Z` 这种 iOS `ISO8601DateFormatter` 能直接吃的形式。"""
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=_dt.timezone.utc)
    return moment.astimezone(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_iso(text: str) -> _dt.datetime | None:
    """宽容解析 ISO8601（含 +08:00 / 无时区 / 小数点秒）。"""
    raw = (text or "").strip()
    if not raw:
        return None
    candidate = raw.replace("Z", "+00:00")
    try:
        parsed = _dt.datetime.fromisoformat(candidate)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=_dt.timezone.utc)
    return parsed.astimezone(_dt.timezone.utc)


def json_bytes(payload: Any) -> bytes:
    return json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def log(message: str) -> None:
    """只打状态，不打凭据。"""
    stamp = _dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    sys.stderr.write("[gamemate-bridge %s] %s\n" % (stamp, message))
    sys.stderr.flush()


# --------------------------------------------------------------------------- #
# 配置
# --------------------------------------------------------------------------- #


@dataclasses.dataclass
class BridgeConfig:
    """运行期配置。全部可由 `config.env` 或同名大写环境变量覆盖。"""

    host: str = "0.0.0.0"
    port: int = DEFAULT_PORT
    cert_file: str = ""
    key_file: str = ""
    token: str = ""
    public_ip: str = ""
    hermes_url: str = DEFAULT_HERMES_URL
    hermes_bin: str = DEFAULT_HERMES_BIN
    data_dir: str = DEFAULT_DATA_DIR
    briefing_dir: str = ""
    rate_limit_per_minute: int = RATE_LIMIT_PER_MINUTE
    auth_fail_limit: int = AUTH_FAIL_LIMIT
    auth_lock_seconds: float = AUTH_LOCK_SECONDS
    max_backup_bytes: int = MAX_BACKUP_BYTES

    # 派生目录 -------------------------------------------------------------

    @property
    def tasks_dir(self) -> str:
        return os.path.join(self.data_dir, "tasks")

    @property
    def backup_dir(self) -> str:
        return os.path.join(self.data_dir, "backup")

    @property
    def resolved_briefing_dir(self) -> str:
        return self.briefing_dir or os.path.join(self.data_dir, "briefings")

    def ensure_dirs(self) -> None:
        for path in (self.data_dir, self.tasks_dir, self.backup_dir, self.resolved_briefing_dir):
            os.makedirs(path, exist_ok=True)


def read_env_file(path: str) -> dict[str, str]:
    """读 `KEY=VALUE` 形式的环境文件；文件不存在返回空字典（不抛异常）。"""
    values: dict[str, str] = {}
    try:
        with open(path, "r", encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, _, value = line.partition("=")
                key = key.strip()
                value = value.strip()
                if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                    value = value[1:-1]
                values[key] = value
    except OSError:
        return {}
    return values


_ENV_ALIASES = {
    "BRIDGE_HOST": "host",
    "BRIDGE_PORT": "port",
    "BRIDGE_CERT_FILE": "cert_file",
    "BRIDGE_KEY_FILE": "key_file",
    "BRIDGE_TOKEN": "token",
    "BRIDGE_PUBLIC_IP": "public_ip",
    "HERMES_URL": "hermes_url",
    "HERMES_BIN": "hermes_bin",
    "BRIDGE_DATA_DIR": "data_dir",
    "BRIDGE_BRIEFING_DIR": "briefing_dir",
    "BRIDGE_RATE_LIMIT": "rate_limit_per_minute",
    "BRIDGE_AUTH_FAIL_LIMIT": "auth_fail_limit",
    "BRIDGE_AUTH_LOCK_SECONDS": "auth_lock_seconds",
}

_INT_FIELDS = {"port", "rate_limit_per_minute", "auth_fail_limit", "max_backup_bytes"}
_FLOAT_FIELDS = {"auth_lock_seconds"}


def load_config(config_file: str | None = None, env: dict[str, str] | None = None) -> BridgeConfig:
    """配置优先级：显式环境变量 > config.env > 内置默认值。

    Token 只从环境/文件读，绝不在代码里留任何默认值。
    """
    environment = dict(os.environ if env is None else env)
    fields = BridgeConfig.__dataclass_fields__
    merged: dict[str, str] = {}

    candidate_files: list[str] = []
    explicit = config_file or environment.get("BRIDGE_CONFIG_FILE")
    if explicit:
        candidate_files.append(explicit)
    else:
        candidate_files.append(DEFAULT_CONFIG_FILE)

    # 文件里的键既可能是 BRIDGE_PORT，也可能是 port；两种都认
    for path in candidate_files:
        for key, value in read_env_file(path).items():
            field_name = _ENV_ALIASES.get(key)
            if field_name is None and key in fields:
                field_name = key
            if field_name is not None:
                merged[field_name] = value

    # 显式环境变量优先级最高
    for env_key, field_name in _ENV_ALIASES.items():
        if environment.get(env_key):
            merged[field_name] = environment[env_key]

    kwargs: dict[str, Any] = {}
    for key, value in merged.items():
        if key not in fields or (key == "briefing_dir" and not value):
            continue
        if key in _INT_FIELDS:
            try:
                kwargs[key] = int(value)
            except (TypeError, ValueError):
                continue
        elif key in _FLOAT_FIELDS:
            try:
                kwargs[key] = float(value)
            except (TypeError, ValueError):
                continue
        else:
            kwargs[key] = value

    config = BridgeConfig(**kwargs)
    if config.briefing_dir == "":
        config.briefing_dir = os.path.join(config.data_dir, "briefings")
    return config


def validate_config(config: BridgeConfig) -> list[str]:
    """返回人类可读的问题清单；空列表表示可以启动。"""
    problems: list[str] = []
    if not config.token:
        problems.append("缺少 BEARER_TOKEN（跑 install.sh 生成，或设 BRIDGE_TOKEN）")
    elif len(config.token) < 16:
        problems.append("BEARER_TOKEN 太短（至少 16 个字符，install.sh 会生成 64 位 hex）")
    if not config.cert_file or not os.path.isfile(config.cert_file):
        problems.append("证书文件不存在：%s" % (config.cert_file or "<未配置>"))
    if not config.key_file or not os.path.isfile(config.key_file):
        problems.append("私钥文件不存在：%s" % (config.key_file or "<未配置>"))
    if not (1 <= int(config.port) <= 65535):
        problems.append("端口不合法：%s" % config.port)
    return problems


# --------------------------------------------------------------------------- #
# 安全闸门：限频 + 连续鉴权失败锁定（纯逻辑，注入时钟即可单测）
# --------------------------------------------------------------------------- #


class SecurityGate:
    """按源 IP 的滑动窗口限频与连续鉴权失败锁定。

    * 限频：`rate_limit_per_minute` 秒窗口内的请求数超过上限就拒；
    * 锁定：连续 `auth_fail_limit` 次鉴权失败后锁 `auth_lock_seconds`；
      一次成功鉴权会把连续失败计数清零。

    全部时间来自注入的 `clock`，单测里可以直接把时间「快进」。
    """

    def __init__(
        self,
        rate_limit_per_minute: int = RATE_LIMIT_PER_MINUTE,
        window_seconds: float = RATE_WINDOW_SECONDS,
        auth_fail_limit: int = AUTH_FAIL_LIMIT,
        lock_seconds: float = AUTH_LOCK_SECONDS,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self.rate_limit = max(1, int(rate_limit_per_minute))
        self.window_seconds = float(window_seconds)
        self.auth_fail_limit = max(1, int(auth_fail_limit))
        self.lock_seconds = float(lock_seconds)
        self.clock = clock
        self._lock = threading.Lock()
        self._hits: dict[str, list[float]] = {}
        self._failures: dict[str, list[float]] = {}
        self._locked_until: dict[str, float] = {}

    # -- 限频 ---------------------------------------------------------------

    def rate_limited(self, ip: str) -> bool:
        now = self.clock()
        with self._lock:
            timestamps = [t for t in self._hits.get(ip, []) if now - t < self.window_seconds]
            if len(timestamps) >= self.rate_limit:
                self._hits[ip] = timestamps
                return True
            timestamps.append(now)
            self._hits[ip] = timestamps
            return False

    # -- 锁定 ---------------------------------------------------------------

    def is_locked(self, ip: str) -> bool:
        now = self.clock()
        with self._lock:
            until = self._locked_until.get(ip)
            if until is None:
                return False
            if now >= until:
                self._locked_until.pop(ip, None)
                self._failures.pop(ip, None)
                return False
            return True

    def lock_remaining(self, ip: str) -> int:
        now = self.clock()
        with self._lock:
            until = self._locked_until.get(ip)
            if until is None:
                return 0
            return max(0, int(round(until - now)))

    def record_failure(self, ip: str) -> None:
        now = self.clock()
        with self._lock:
            failures = [t for t in self._failures.get(ip, []) if now - t < self.lock_seconds]
            failures.append(now)
            if len(failures) >= self.auth_fail_limit:
                self._locked_until[ip] = now + self.lock_seconds
                self._failures[ip] = []
            else:
                self._failures[ip] = failures

    def record_success(self, ip: str) -> None:
        with self._lock:
            self._failures.pop(ip, None)
            self._locked_until.pop(ip, None)

    def failure_count(self, ip: str) -> int:
        with self._lock:
            return len(self._failures.get(ip, []))

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()
            self._failures.clear()
            self._locked_until.clear()


def verify_bearer(header_value: str | None, expected_token: str) -> bool:
    """`Authorization: Bearer <TOKEN>` 的恒定时间校验。"""
    if not expected_token:
        return False
    if not header_value:
        return False
    parts = header_value.strip().split(None, 1)
    if len(parts) != 2 or parts[0].lower() != "bearer":
        return False
    return hmac.compare_digest(parts[1].strip(), expected_token)


# --------------------------------------------------------------------------- #
# Hermes Agent 后端：优先走本机 OpenAI 兼容 Gateway，其次安全降级到 CLI
# --------------------------------------------------------------------------- #


class HermesBackend:
    """与 Hermes Agent 通信的唯一出口。

    优先级：
      1. 本机 OpenAI 兼容 Gateway（默认 ``http://127.0.0.1:8642``）；
      2. Gateway 不可用时降级调用 ``hermes`` CLI 子进程。

    子进程一律走 ``shell=False``：参数用列表传，prompt 走 stdin，
    既避开 shell 注入，也不受命令行长度限制。
    """

    def __init__(
        self,
        gateway_url: str = DEFAULT_HERMES_URL,
        cli_bin: str = DEFAULT_HERMES_BIN,
        timeout: float = CHAT_TIMEOUT_SECONDS,
    ) -> None:
        self.gateway_url = (gateway_url or "").rstrip("/")
        self.cli_bin = cli_bin or DEFAULT_HERMES_BIN
        self.timeout = float(timeout)

    # -- 探测 ---------------------------------------------------------------

    def cli_available(self) -> bool:
        if not self.cli_bin:
            return False
        if os.path.sep in self.cli_bin:
            return os.path.isfile(self.cli_bin) and os.access(self.cli_bin, os.X_OK)
        return shutil.which(self.cli_bin) is not None

    def gateway_available(self) -> bool:
        if not self.gateway_url:
            return False
        try:
            request = urllib.request.Request(self.gateway_url + "/v1/models", method="GET")
            with urllib.request.urlopen(request, timeout=2.0) as response:
                return 200 <= int(response.status) < 300
        except Exception:
            return False

    def health(self) -> dict[str, Any]:
        gateway = self.gateway_available()
        cli = self.cli_available()
        if gateway:
            mode = "gateway"
        elif cli:
            mode = "cli"
        else:
            mode = "unavailable"
        return {
            "gateway": gateway,
            "cli": cli,
            "mode": mode,
            "gatewayUrl": self.gateway_url,
        }

    # -- 对话 ---------------------------------------------------------------

    def complete(self, messages: list[dict[str, str]], job: str = "") -> str:
        """一次性拿完整回复。Gateway 失败自动降级 CLI。"""
        chunks = list(self.stream(messages, job=job))
        return "".join(chunks)

    def stream(self, messages: list[dict[str, str]], job: str = "") -> Iterable[str]:
        """逐块产出文本。Gateway 的 SSE 原样透传，CLI 兜底一次性产出。"""
        if self.gateway_url:
            try:
                yielded = False
                for chunk in self._gateway_stream(messages):
                    yielded = True
                    yield chunk
                if yielded:
                    return
            except _BackendUnavailable:
                pass
            except Exception as error:  # noqa: BLE001 - 任何网关异常都降级
                log("Gateway 调用失败，降级 CLI：%s" % type(error).__name__)
        for chunk in self._cli_stream(messages, job=job):
            yield chunk

    def _gateway_payload(self, messages: list[dict[str, str]], stream: bool) -> bytes:
        return json_bytes({"model": "hermes", "messages": messages, "stream": stream})

    def _gateway_stream(self, messages: list[dict[str, str]]) -> Iterable[str]:
        if not self.gateway_url:
            raise _BackendUnavailable()
        request = urllib.request.Request(
            self.gateway_url + "/v1/chat/completions",
            data=self._gateway_payload(messages, stream=True),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        try:
            response = urllib.request.urlopen(request, timeout=self.timeout)
        except Exception as error:  # noqa: BLE001
            raise _BackendUnavailable() from error

        with response:
            if not (200 <= int(response.status) < 300):
                raise _BackendUnavailable()
            for raw in response:
                line = raw.decode("utf-8", "replace").strip()
                if not line or not line.startswith("data:"):
                    continue
                payload = line[5:].strip()
                if payload == "[DONE]":
                    break
                try:
                    event = json.loads(payload)
                except ValueError:
                    continue
                for choice in event.get("choices") or []:
                    delta = (choice.get("delta") or {}).get("content")
                    if delta:
                        yield delta

    def _cli_stream(self, messages: list[dict[str, str]], job: str = "") -> Iterable[str]:
        prompt = build_cli_prompt(messages, job=job)
        stdout = self._run_cli(prompt)
        if stdout:
            yield stdout

    def _run_cli(self, prompt: str) -> str:
        if not self.cli_available():
            raise _BackendUnavailable("Hermes Gateway 与 CLI 都不可用")
        argv = [self.cli_bin, "run", "--input", "-"]
        try:
            completed = subprocess.run(
                argv,
                input=prompt,
                capture_output=True,
                text=True,
                timeout=self.timeout,
                shell=False,  # 绝不开 shell
                check=False,
            )
        except FileNotFoundError as error:
            raise _BackendUnavailable("找不到 hermes 可执行文件") from error
        except subprocess.TimeoutExpired as error:
            raise _BackendUnavailable("hermes CLI 超时") from error
        if completed.returncode != 0:
            detail = (completed.stderr or "").strip().splitlines()
            raise _BackendUnavailable(detail[-1] if detail else "hermes CLI 返回非零")
        return (completed.stdout or "").strip()


class _BackendUnavailable(RuntimeError):
    """内部信号：这条路径不可用，换下一条。"""


def build_cli_prompt(messages: list[dict[str, str]], job: str = "") -> str:
    """把 OpenAI 兼容的 messages 摊平成 CLI 可吃的纯文本。"""
    parts: list[str] = []
    if job:
        parts.append("[job] %s" % job)
    for message in messages or []:
        role = str(message.get("role") or "user").strip()
        content = str(message.get("content") or "").strip()
        if not content:
            continue
        parts.append("[%s] %s" % (role, content))
    return "\n\n".join(parts)


# --------------------------------------------------------------------------- #
# 云端异步重任务队列
# --------------------------------------------------------------------------- #

TASK_QUEUED = "queued"
TASK_RUNNING = "running"
TASK_SUCCEEDED = "succeeded"
TASK_FAILED = "failed"
TASK_CANCELLED = "cancelled"
TASK_TERMINAL = {TASK_SUCCEEDED, TASK_FAILED, TASK_CANCELLED}


def empty_report(goal: str) -> dict[str, Any]:
    return {
        "title": goal,
        "executiveSummary": "",
        "comparisonHeaders": [],
        "comparisonRows": [],
        "chartSeries": [],
        "sections": [],
        "actionItems": [],
        "dataGaps": [],
        "sources": [],
        "generatedAt": utc_now_iso(),
    }


def normalize_report(raw: Any, goal: str) -> dict[str, Any]:
    """把 Hermes 返回的东西（JSON / 纯文本 / 不完整 JSON）收成报告载荷。

    键名与 iOS `DeepTaskReportPayload` 完全一致，手机端可以直接解码。
    """
    report = empty_report(goal)
    if isinstance(raw, str):
        text = raw.strip()
        if not text:
            return report
        try:
            raw = json.loads(text)
        except ValueError:
            return report_from_markdown(text, goal)
    if not isinstance(raw, dict):
        return report

    report["title"] = _clean_text(raw.get("title")) or goal
    report["executiveSummary"] = _clean_text(raw.get("executiveSummary"))
    report["comparisonHeaders"] = _clean_texts(raw.get("comparisonHeaders"))
    rows: list[list[str]] = []
    for row in raw.get("comparisonRows") or []:
        if isinstance(row, (list, tuple)):
            rows.append([_clean_text(cell) for cell in row])
    report["comparisonRows"] = rows
    report["chartSeries"] = _normalize_series(raw.get("chartSeries"))
    report["sections"] = _normalize_sections(raw.get("sections"))
    report["actionItems"] = _clean_texts(raw.get("actionItems"))
    report["dataGaps"] = _clean_texts(raw.get("dataGaps"))
    report["sources"] = _normalize_sources(raw.get("sources"))
    report["generatedAt"] = utc_now_iso()
    return report


def report_from_markdown(text: str, goal: str) -> dict[str, Any]:
    """模型没按 JSON 交付时的兜底：正文按段落收进「调研正文」板块。"""
    report = empty_report(goal)
    paragraphs = [p.strip() for p in re.split(r"\n{2,}", text) if p.strip()]
    if not paragraphs:
        report["executiveSummary"] = text.strip()[:280]
        return report
    report["executiveSummary"] = paragraphs[0][:280]
    report["sections"] = [{"heading": "调研正文", "bullets": paragraphs}]
    return report


def report_to_markdown(report: dict[str, Any]) -> str:
    lines: list[str] = []
    title = report.get("title") or ""
    if title:
        lines.append("# " + title)
        lines.append("")
    summary = report.get("executiveSummary") or ""
    if summary:
        lines.append(summary)
        lines.append("")
    headers = report.get("comparisonHeaders") or []
    rows = report.get("comparisonRows") or []
    if headers and rows:
        lines.append("| " + " | ".join(headers) + " |")
        lines.append("| " + " | ".join("---" for _ in headers) + " |")
        for row in rows:
            padded = list(row) + ["—"] * (len(headers) - len(row))
            lines.append("| " + " | ".join(padded[: len(headers)]) + " |")
        lines.append("")
    for section in report.get("sections") or []:
        heading = section.get("heading") or ""
        if heading:
            lines.append("## " + heading)
        for bullet in section.get("bullets") or []:
            lines.append("- " + bullet)
        lines.append("")
    actions = report.get("actionItems") or []
    if actions:
        lines.append("## 可以立刻做的事")
        for item in actions:
            lines.append("- " + item)
        lines.append("")
    gaps = report.get("dataGaps") or []
    if gaps:
        lines.append("## 还没拿到的数据")
        for item in gaps:
            lines.append("- " + item)
        lines.append("")
    sources = report.get("sources") or []
    if sources:
        lines.append("## 来源")
        for source in sources:
            label = source.get("title") or source.get("url") or ""
            url = source.get("url") or ""
            lines.append("- %s %s" % (label, url))
        lines.append("")
    return "\n".join(lines).strip() + "\n"


def _clean_text(value: Any) -> str:
    if value is None:
        return ""
    return str(value).strip()


def _clean_texts(value: Any) -> list[str]:
    if not isinstance(value, (list, tuple)):
        return []
    return [str(item).strip() for item in value if str(item).strip()]


def _normalize_series(value: Any) -> list[dict[str, Any]]:
    series_out: list[dict[str, Any]] = []
    if not isinstance(value, (list, tuple)):
        return series_out
    for series in value:
        if not isinstance(series, dict):
            continue
        bars: list[dict[str, Any]] = []
        for bar in series.get("bars") or []:
            if not isinstance(bar, dict):
                continue
            try:
                number = float(bar.get("value") or 0)
            except (TypeError, ValueError):
                continue
            bars.append(
                {
                    "label": str(bar.get("label") or "").strip(),
                    "value": number,
                    "note": str(bar.get("note") or "").strip(),
                }
            )
        if bars:
            series_out.append(
                {
                    "title": str(series.get("title") or "").strip(),
                    "unit": str(series.get("unit") or "").strip(),
                    "bars": bars,
                }
            )
    return series_out


def _normalize_sections(value: Any) -> list[dict[str, Any]]:
    sections_out: list[dict[str, Any]] = []
    if not isinstance(value, (list, tuple)):
        return sections_out
    for section in value:
        if not isinstance(section, dict):
            continue
        heading = str(section.get("heading") or "").strip()
        bullets = _clean_texts(section.get("bullets"))
        if heading or bullets:
            sections_out.append({"heading": heading, "bullets": bullets})
    return sections_out


def _normalize_sources(value: Any) -> list[dict[str, Any]]:
    sources_out: list[dict[str, Any]] = []
    if not isinstance(value, (list, tuple)):
        return sources_out
    seen: set[str] = set()
    for source in value:
        if isinstance(source, str):
            url = source.strip()
            title = url
            snippet = ""
        elif isinstance(source, dict):
            url = str(source.get("url") or "").strip()
            title = str(source.get("title") or "").strip() or url
            snippet = str(source.get("snippet") or "").strip()
        else:
            continue
        if not url or url in seen:
            continue
        seen.add(url)
        sources_out.append(
            {
                "title": title,
                "url": url,
                "domain": source_domain(url),
                "snippet": snippet,
            }
        )
    return sources_out


def source_domain(url: str) -> str:
    try:
        return (urllib.parse.urlsplit(url).hostname or "").lower()
    except ValueError:
        return ""


class TaskQueue:
    """云端异步重任务：后台线程跑 Hermes Agent，进度与成品落盘。

    App 关掉也能继续跑；手机回来按 id 轮询即可。
    """

    def __init__(
        self,
        store_dir: str,
        runner: Callable[[str, Callable[[float, str], None]], dict[str, Any]],
        max_workers: int = 2,
    ) -> None:
        self.store_dir = store_dir
        self.runner = runner
        self._lock = threading.Lock()
        self._jobs: queue.Queue[str] = queue.Queue()
        self._cancel_flags: dict[str, threading.Event] = {}
        self._records: dict[str, dict[str, Any]] = {}
        os.makedirs(store_dir, exist_ok=True)
        self._load_existing()
        self._workers = [
            threading.Thread(target=self._worker_loop, name="gm-task-%d" % index, daemon=True)
            for index in range(max(1, max_workers))
        ]
        for worker in self._workers:
            worker.start()

    # -- 持久化 -------------------------------------------------------------

    def _task_path(self, task_id: str) -> str:
        safe = re.sub(r"[^A-Za-z0-9_-]", "-", task_id) or uuid.uuid4().hex
        return os.path.join(self.store_dir, safe + ".json")

    def _load_existing(self) -> None:
        try:
            names = sorted(os.listdir(self.store_dir))
        except OSError:
            return
        for name in names:
            if not name.endswith(".json"):
                continue
            try:
                with open(os.path.join(self.store_dir, name), "r", encoding="utf-8") as handle:
                    record = json.load(handle)
            except (OSError, ValueError):
                continue
            if not isinstance(record, dict) or "id" not in record:
                continue
            # 上次进程被杀在半路：还在 running 的任务收回 queued，重启后继续
            if record.get("status") in (TASK_QUEUED, TASK_RUNNING):
                record["status"] = TASK_QUEUED
                record["stepText"] = "等待重启后继续"
            self._records[record["id"]] = record

    def _persist(self, record: dict[str, Any]) -> None:
        try:
            os.makedirs(self.store_dir, exist_ok=True)
            tmp = self._task_path(record["id"]) + ".tmp"
            with open(tmp, "w", encoding="utf-8") as handle:
                json.dump(record, handle, ensure_ascii=False, indent=1)
            os.replace(tmp, self._task_path(record["id"]))
        except OSError as error:
            log("任务落盘失败：%s" % error)

    # -- 对外 ---------------------------------------------------------------

    def submit(self, goal: str) -> dict[str, Any]:
        record = {
            "id": uuid.uuid4().hex,
            "goal": goal,
            "status": TASK_QUEUED,
            "progress": 0.0,
            "stepText": "已排队，马上开始",
            "createdAt": utc_now_iso(),
            "updatedAt": utc_now_iso(),
            "finishedAt": None,
            "errorNote": None,
            "report": None,
            "markdown": "",
            "html": "",
        }
        with self._lock:
            self._records[record["id"]] = record
            self._cancel_flags[record["id"]] = threading.Event()
            self._persist(record)
        self._jobs.put(record["id"])
        return dict(record)

    def get(self, task_id: str) -> dict[str, Any] | None:
        with self._lock:
            record = self._records.get(task_id)
            return dict(record) if record else None

    def list(self, limit: int = 50) -> list[dict[str, Any]]:
        with self._lock:
            records = [dict(record) for record in self._records.values()]
        records.sort(key=lambda item: item.get("createdAt") or "", reverse=True)
        return records[: max(1, limit)]

    def cancel(self, task_id: str) -> bool:
        with self._lock:
            record = self._records.get(task_id)
            if record is None:
                return False
            if record.get("status") in TASK_TERMINAL:
                return True
            flag = self._cancel_flags.get(task_id)
            if flag is not None:
                flag.set()
            record["status"] = TASK_CANCELLED
            record["stepText"] = "已取消"
            record["updatedAt"] = utc_now_iso()
            record["finishedAt"] = record["updatedAt"]
            self._persist(record)
            return True

    def wait_idle(self, timeout: float = 5.0) -> bool:
        """等队列跑空（单测用）。"""
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            with self._lock:
                pending = any(
                    record.get("status") in (TASK_QUEUED, TASK_RUNNING)
                    for record in self._records.values()
                )
            if not pending:
                return True
            time.sleep(0.01)
        return False

    # -- 内部 ---------------------------------------------------------------

    def _worker_loop(self) -> None:
        while True:
            task_id = self._jobs.get()
            try:
                self._run_one(task_id)
            except Exception as error:  # noqa: BLE001 - 后台线程绝不能死
                log("任务执行异常：%s" % type(error).__name__)
                with self._lock:
                    record = self._records.get(task_id)
                    if record is not None and record.get("status") not in TASK_TERMINAL:
                        record["status"] = TASK_FAILED
                        record["errorNote"] = "后台执行异常"
                        record["updatedAt"] = utc_now_iso()
                        record["finishedAt"] = record["updatedAt"]
                        self._persist(record)
            finally:
                self._jobs.task_done()

    def _run_one(self, task_id: str) -> None:
        with self._lock:
            record = self._records.get(task_id)
            if record is None:
                return
            if record.get("status") == TASK_CANCELLED:
                return
            cancel_flag = self._cancel_flags.setdefault(task_id, threading.Event())
            record["status"] = TASK_RUNNING
            record["stepText"] = "云端正在调研"
            record["progress"] = 0.05
            record["updatedAt"] = utc_now_iso()
            self._persist(record)
            goal = record["goal"]

        def progress(value: float, text: str) -> None:
            with self._lock:
                current = self._records.get(task_id)
                if current is None or current.get("status") == TASK_CANCELLED:
                    return
                current["progress"] = max(0.0, min(1.0, float(value)))
                if text:
                    current["stepText"] = text
                current["updatedAt"] = utc_now_iso()
                self._persist(current)

        try:
            payload = self.runner(goal, progress)
        except _BackendCancelled:
            return
        except Exception as error:  # noqa: BLE001
            with self._lock:
                current = self._records.get(task_id)
                if current is not None and current.get("status") != TASK_CANCELLED:
                    current["status"] = TASK_FAILED
                    current["errorNote"] = "%s 没跑完" % type(error).__name__
                    current["stepText"] = "云端执行失败"
                    current["updatedAt"] = utc_now_iso()
                    current["finishedAt"] = current["updatedAt"]
                    self._persist(current)
            return

        if cancel_flag.is_set():
            return

        with self._lock:
            current = self._records.get(task_id)
            if current is None or current.get("status") == TASK_CANCELLED:
                return
            current["status"] = TASK_SUCCEEDED
            current["progress"] = 1.0
            current["stepText"] = "云端已完成"
            current["report"] = payload.get("report")
            current["markdown"] = payload.get("markdown", "")
            current["html"] = payload.get("html", "")
            current["updatedAt"] = utc_now_iso()
            current["finishedAt"] = current["updatedAt"]
            self._persist(current)


class _BackendCancelled(RuntimeError):
    """内部信号：任务在跑的过程中被取消。"""


# --------------------------------------------------------------------------- #
# 简报仓库
# --------------------------------------------------------------------------- #


class BriefingStore:
    def __init__(self, directory: str) -> None:
        self.directory = directory
        os.makedirs(directory, exist_ok=True)

    def write(self, item: dict[str, Any]) -> dict[str, Any]:
        record = {
            "id": str(item.get("id") or uuid.uuid4().hex),
            "topicTitle": str(item.get("topicTitle") or "云端简报"),
            "generatedAt": str(item.get("generatedAt") or utc_now_iso()),
            "summaryLine": str(item.get("summaryLine") or ""),
            "markdownBody": str(item.get("markdownBody") or ""),
            "sources": _normalize_sources(item.get("sources")),
        }
        path = os.path.join(self.directory, record["id"] + ".json")
        tmp = path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as handle:
            json.dump(record, handle, ensure_ascii=False, indent=1)
        os.replace(tmp, path)
        return record

    def list(self, since: _dt.datetime | None = None, limit: int = 60) -> list[dict[str, Any]]:
        try:
            names = sorted(os.listdir(self.directory))
        except OSError:
            return []
        items: list[dict[str, Any]] = []
        for name in names:
            if not name.endswith(".json"):
                continue
            try:
                with open(os.path.join(self.directory, name), "r", encoding="utf-8") as handle:
                    item = json.load(handle)
            except (OSError, ValueError):
                continue
            if not isinstance(item, dict):
                continue
            if since is not None:
                generated = parse_iso(str(item.get("generatedAt") or ""))
                if generated is None or generated <= since:
                    continue
            items.append(item)
        items.sort(key=lambda entry: str(entry.get("generatedAt") or ""), reverse=True)
        return items[: max(1, limit)]

    def latest_timestamp(self) -> str | None:
        items = self.list(limit=1)
        return items[0].get("generatedAt") if items else None


# --------------------------------------------------------------------------- #
# 加密云备份
# --------------------------------------------------------------------------- #


class BackupStore:
    """跨重装个人数据备份。10MB 上限 + 落盘前算 SHA-256。"""

    def __init__(self, directory: str, max_bytes: int = MAX_BACKUP_BYTES) -> None:
        self.directory = directory
        self.max_bytes = int(max_bytes)
        os.makedirs(directory, exist_ok=True)

    @property
    def payload_path(self) -> str:
        return os.path.join(self.directory, "latest.json")

    @property
    def meta_path(self) -> str:
        return os.path.join(self.directory, "latest.meta.json")

    def put(self, raw: bytes) -> dict[str, Any]:
        if len(raw) > self.max_bytes:
            raise PayloadTooLarge(len(raw), self.max_bytes)
        try:
            json.loads(raw.decode("utf-8"))
        except (ValueError, UnicodeDecodeError) as error:
            raise BadRequest("备份体必须是 JSON") from error
        digest = sha256_hex(raw)
        tmp = self.payload_path + ".tmp"
        with open(tmp, "wb") as handle:
            handle.write(raw)
        os.replace(tmp, self.payload_path)
        meta = {
            "sha256": digest,
            "size": len(raw),
            "updatedAt": utc_now_iso(),
            "version": PROTOCOL_VERSION,
        }
        tmp_meta = self.meta_path + ".tmp"
        with open(tmp_meta, "w", encoding="utf-8") as handle:
            json.dump(meta, handle, ensure_ascii=False, indent=1)
        os.replace(tmp_meta, self.meta_path)
        return meta

    def latest(self) -> dict[str, Any] | None:
        try:
            with open(self.payload_path, "rb") as handle:
                raw = handle.read()
        except OSError:
            return None
        try:
            with open(self.meta_path, "r", encoding="utf-8") as handle:
                meta = json.load(handle)
        except (OSError, ValueError):
            meta = {}
        digest = sha256_hex(raw)
        stored = str(meta.get("sha256") or "")
        if stored and not hmac.compare_digest(stored, digest):
            raise ChecksumMismatch()
        try:
            payload = json.loads(raw.decode("utf-8"))
        except (ValueError, UnicodeDecodeError) as error:
            raise ChecksumMismatch() from error
        return {
            "sha256": digest,
            "size": len(raw),
            "updatedAt": meta.get("updatedAt") or utc_now_iso(),
            "payload": payload,
        }


class BadRequest(ValueError):
    pass


class PayloadTooLarge(ValueError):
    def __init__(self, size: int, limit: int) -> None:
        super().__init__("备份体 %d 字节，超过上限 %d 字节" % (size, limit))
        self.size = size
        self.limit = limit


class ChecksumMismatch(RuntimeError):
    pass


# --------------------------------------------------------------------------- #
# 应用层：路由 + 鉴权 + 限频（不依赖 socket，方便单测直接调）
# --------------------------------------------------------------------------- #


class Response:
    __slots__ = ("status", "body", "headers")

    def __init__(self, status: int, body: bytes = b"", headers: dict[str, str] | None = None) -> None:
        self.status = status
        self.body = body
        self.headers = headers or {}

    @classmethod
    def json(cls, status: int, payload: Any, headers: dict[str, str] | None = None) -> "Response":
        merged = {"Content-Type": "application/json; charset=utf-8"}
        merged.update(headers or {})
        return cls(status, json_bytes(payload), merged)


def error_payload(code: str, message: str) -> dict[str, Any]:
    return {"error": {"code": code, "message": message, "at": utc_now_iso()}}


class BridgeApp:
    """纯逻辑层：给 (method, path, query, headers, body) 返回 :class:`Response`。

    HTTP 与 TLS 由 :class:`BridgeHTTPServer` 负责，这一层不碰 socket，
    所以单测可以直接构造请求，也可以走真 TLS 端到端。
    """

    def __init__(
        self,
        config: BridgeConfig,
        backend: HermesBackend | None = None,
        gate: SecurityGate | None = None,
        tasks: TaskQueue | None = None,
        briefings: BriefingStore | None = None,
        backups: BackupStore | None = None,
        started_at: float | None = None,
    ) -> None:
        self.config = config
        config.ensure_dirs()
        self.backend = backend or HermesBackend(
            gateway_url=config.hermes_url,
            cli_bin=config.hermes_bin,
        )
        self.gate = gate or SecurityGate(
            rate_limit_per_minute=config.rate_limit_per_minute,
            auth_fail_limit=config.auth_fail_limit,
            lock_seconds=config.auth_lock_seconds,
        )
        self.briefings = briefings or BriefingStore(config.resolved_briefing_dir)
        self.backups = backups or BackupStore(config.backup_dir, max_bytes=config.max_backup_bytes)
        self.tasks = tasks or TaskQueue(config.tasks_dir, self._run_cloud_task)
        self.started_at = time.monotonic() if started_at is None else started_at

    # -- 入口 ---------------------------------------------------------------

    def handle(
        self,
        method: str,
        path: str,
        query: dict[str, str],
        headers: dict[str, str],
        body: bytes,
        client_ip: str,
    ) -> Response:
        method = (method or "GET").upper()

        if self.gate.is_locked(client_ip):
            return Response.json(
                429,
                error_payload("ip_locked", "连续鉴权失败太多次，先歇一会儿"),
                {"Retry-After": str(max(1, self.gate.lock_remaining(client_ip)))},
            )

        if self.gate.rate_limited(client_ip):
            return Response.json(
                429,
                error_payload("rate_limited", "请求有点密，慢一点"),
                {"Retry-After": "60"},
            )

        if not verify_bearer(headers.get("Authorization") or headers.get("authorization"), self.config.token):
            self.gate.record_failure(client_ip)
            return Response.json(401, error_payload("unauthorized", "凭据不对"))

        self.gate.record_success(client_ip)

        try:
            return self._route(method, path, query, body)
        except BadRequest as error:
            return Response.json(400, error_payload("bad_request", str(error)))
        except PayloadTooLarge as error:
            return Response.json(413, error_payload("payload_too_large", str(error)))
        except ChecksumMismatch:
            return Response.json(500, error_payload("checksum_mismatch", "备份校验和对不上"))
        except _BackendUnavailable as error:
            return Response.json(503, error_payload("backend_unavailable", str(error) or "Hermes 暂时不可用"))
        except Exception as error:  # noqa: BLE001
            log("未处理异常：%s" % type(error).__name__)
            return Response.json(500, error_payload("internal", "服务端出了点问题"))

    # -- 路由 ---------------------------------------------------------------

    def _route(self, method: str, path: str, query: dict[str, str], body: bytes) -> Response:
        if path in ("/v1/health", "/v1/health/"):
            if method != "GET":
                return self._method_not_allowed("GET")
            return Response.json(200, self.health())

        if path in ("/v1/chat", "/v1/chat/"):
            if method != "POST":
                return self._method_not_allowed("POST")
            return self._chat(body)

        if path in ("/v1/tasks", "/v1/tasks/"):
            if method == "POST":
                return self._submit_task(body)
            if method == "GET":
                return Response.json(200, {"tasks": self.tasks.list()})
            return self._method_not_allowed("GET, POST")

        task_match = re.match(r"^/v1/tasks/([^/]+)/cancel/?$", path)
        if task_match:
            if method != "POST":
                return self._method_not_allowed("POST")
            task_id = urllib.parse.unquote(task_match.group(1))
            if not self.tasks.cancel(task_id):
                return Response.json(404, error_payload("not_found", "没有这个任务"))
            return Response.json(200, self.tasks.get(task_id) or {})

        task_match = re.match(r"^/v1/tasks/([^/]+)/?$", path)
        if task_match:
            if method != "GET":
                return self._method_not_allowed("GET")
            task_id = urllib.parse.unquote(task_match.group(1))
            record = self.tasks.get(task_id)
            if record is None:
                return Response.json(404, error_payload("not_found", "没有这个任务"))
            return Response.json(200, record)

        if path in ("/v1/briefings", "/v1/briefings/"):
            if method != "GET":
                return self._method_not_allowed("GET")
            since = parse_iso(query.get("since", ""))
            items = self.briefings.list(since=since)
            return Response.json(
                200,
                {
                    "serverTime": utc_now_iso(),
                    "since": query.get("since", ""),
                    "items": items,
                },
            )

        if path in ("/v1/briefings/trigger", "/v1/briefings/trigger/"):
            if method != "POST":
                return self._method_not_allowed("POST")
            return self._trigger_briefing(body)

        if path in ("/v1/backup", "/v1/backup/"):
            if method != "PUT":
                return self._method_not_allowed("PUT")
            meta = self.backups.put(body)
            return Response.json(200, {"stored": True, **meta})

        if path in ("/v1/backup/latest", "/v1/backup/latest/"):
            if method != "GET":
                return self._method_not_allowed("GET")
            latest = self.backups.latest()
            if latest is None:
                return Response.json(404, error_payload("not_found", "还没有云端备份"))
            return Response.json(200, latest)

        return Response.json(404, error_payload("not_found", "没有这个接口"))

    def _method_not_allowed(self, allowed: str) -> Response:
        return Response.json(
            405,
            error_payload("method_not_allowed", "只接受 %s" % allowed),
            {"Allow": allowed},
        )

    # -- /v1/health ---------------------------------------------------------

    def health(self) -> dict[str, Any]:
        return {
            "service": "gamemate-hermes-bridge",
            "version": VERSION,
            "protocolVersion": PROTOCOL_VERSION,
            "serverTime": utc_now_iso(),
            "uptimeSeconds": int(max(0.0, time.monotonic() - self.started_at)),
            "publicIp": self.config.public_ip,
            "port": int(self.config.port),
            "hermes": self.backend.health(),
            "limits": {
                "rateLimitPerMinute": self.gate.rate_limit,
                "authFailLimit": self.gate.auth_fail_limit,
                "authLockSeconds": int(self.gate.lock_seconds),
                "maxBackupBytes": self.config.max_backup_bytes,
            },
        }

    # -- /v1/chat -----------------------------------------------------------

    def parse_chat_request(self, body: bytes) -> tuple[list[dict[str, str]], bool]:
        try:
            payload = json.loads(body.decode("utf-8"))
        except (ValueError, UnicodeDecodeError) as error:
            raise BadRequest("请求体必须是 JSON") from error
        if not isinstance(payload, dict):
            raise BadRequest("请求体必须是 JSON 对象")
        raw_messages = payload.get("messages")
        messages: list[dict[str, str]] = []
        if isinstance(raw_messages, list):
            for message in raw_messages:
                if not isinstance(message, dict):
                    continue
                role = str(message.get("role") or "user").strip()
                content = str(message.get("content") or "").strip()
                if content:
                    messages.append({"role": role, "content": content})
        if not messages:
            prompt = str(payload.get("prompt") or "").strip()
            if prompt:
                messages.append({"role": "user", "content": prompt})
        if not messages:
            raise BadRequest("没有要问的内容")
        return messages, bool(payload.get("stream"))

    def _chat(self, body: bytes) -> Response:
        messages, wants_stream = self.parse_chat_request(body)
        if not wants_stream:
            text = self.backend.complete(messages, job="chat")
            if not text.strip():
                return Response.json(502, error_payload("empty_reply", "云端这次没答上来"))
            return Response.json(200, {"text": text, "servedAt": utc_now_iso()})
        return Response(202, b"", {"__stream__": "1", "__messages__": json.dumps(messages)})

    def chat_stream_chunks(self, messages: list[dict[str, str]]) -> Iterable[str]:
        """供 HTTP 层逐块写出的生成器；异常在 HTTP 层转成一条 error 事件。"""
        return self.backend.stream(messages, job="chat")

    # -- /v1/tasks ----------------------------------------------------------

    def _submit_task(self, body: bytes) -> Response:
        try:
            payload = json.loads(body.decode("utf-8")) if body else {}
        except (ValueError, UnicodeDecodeError) as error:
            raise BadRequest("请求体必须是 JSON") from error
        goal = ""
        if isinstance(payload, dict):
            goal = str(payload.get("goal") or payload.get("prompt") or "").strip()
        if not goal:
            raise BadRequest("缺一句要调研什么")
        record = self.tasks.submit(goal)
        return Response.json(202, record)

    def _run_cloud_task(
        self,
        goal: str,
        progress: Callable[[float, str], None],
    ) -> dict[str, Any]:
        progress(0.15, "正在拆解目标")
        messages = [
            {
                "role": "system",
                "content": (
                    "你是云端调研执行体。请围绕用户目标做一次完整调研，"
                    "最后只输出一个 JSON 对象，键为 title / executiveSummary / "
                    "comparisonHeaders / comparisonRows / chartSeries / sections / "
                    "actionItems / dataGaps / sources。不要输出 JSON 之外的任何文字。"
                ),
            },
            {"role": "user", "content": goal},
        ]
        progress(0.35, "正在联网调研")
        text = self.backend.complete(messages, job="task")
        progress(0.75, "正在整理报告")
        report = normalize_report(text, goal)
        markdown = report_to_markdown(report)
        progress(0.95, "正在收尾")
        return {
            "report": report,
            "markdown": markdown,
            "html": build_report_html(report),
        }

    # -- /v1/briefings ------------------------------------------------------

    def _trigger_briefing(self, body: bytes) -> Response:
        topic = "今日干货"
        if body:
            try:
                payload = json.loads(body.decode("utf-8"))
            except (ValueError, UnicodeDecodeError):
                payload = {}
            if isinstance(payload, dict):
                topic = str(payload.get("topic") or topic).strip() or topic

        def worker() -> None:
            try:
                item = generate_briefing(self.backend, topic)
                self.briefings.write(item)
            except Exception as error:  # noqa: BLE001
                log("简报生成失败：%s" % type(error).__name__)

        threading.Thread(target=worker, name="gm-briefing", daemon=True).start()
        return Response.json(202, {"accepted": True, "topic": topic, "triggeredAt": utc_now_iso()})


def generate_briefing(backend: HermesBackend, topic: str) -> dict[str, Any]:
    """让 Hermes 联网生成一份当日主题简报。`daily_briefing.py` 复用同一段逻辑。"""
    messages = [
        {
            "role": "system",
            "content": (
                "你是每日简报作者。联网检索近 24 小时的公开新动态，"
                "写一份中文 Markdown 简报：先一句摘要，再分小标题列要点，"
                "每条要点后面用 Markdown 链接给出处。不编造、不写没有来源的数字。"
            ),
        },
        {"role": "user", "content": "主题：%s。请生成今天这一份。" % topic},
    ]
    body = backend.complete(messages, job="briefing")
    text = (body or "").strip()
    if not text:
        raise _BackendUnavailable("简报内容为空")
    return {
        "id": uuid.uuid4().hex,
        "topicTitle": topic,
        "generatedAt": utc_now_iso(),
        "summaryLine": first_sentence(text, limit=72),
        "markdownBody": text,
        "sources": extract_markdown_sources(text),
    }


def first_sentence(text: str, limit: int = 72) -> str:
    cleaned = re.sub(r"^#+\s*", "", text.strip())
    cleaned = re.sub(r"\s+", " ", cleaned)
    for separator in ("。", "！", "？", "\n", ". "):
        index = cleaned.find(separator)
        if 0 < index <= limit:
            return cleaned[: index + 1].strip()
    return cleaned[:limit].strip()


def extract_markdown_sources(text: str) -> list[dict[str, str]]:
    found: list[dict[str, str]] = []
    seen: set[str] = set()
    for match in re.finditer(r"\[([^\]]+)\]\((https?://[^)\s]+)\)", text):
        title, url = match.group(1).strip(), match.group(2).strip()
        if url in seen:
            continue
        seen.add(url)
        found.append({"title": title or url, "url": url, "domain": source_domain(url), "snippet": ""})
        if len(found) >= 12:
            break
    return found


def build_report_html(report: dict[str, Any]) -> str:
    """离线单文件 HTML：手机端 `DeepTaskReportWebView` 直接渲染与导出。"""
    def escape(value: Any) -> str:
        return (
            str(value)
            .replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace('"', "&quot;")
        )

    parts: list[str] = [
        "<!DOCTYPE html><html lang=\"zh-Hans\"><head><meta charset=\"utf-8\">",
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">",
        "<title>%s</title>" % escape(report.get("title") or "云端调研报告"),
        "<style>",
        ":root{color-scheme:light dark}",
        "body{margin:0;padding:24px 20px 48px;font:16px/1.75 -apple-system,'PingFang SC',sans-serif;",
        "background:#f2f4f1;color:#1a1f1b}",
        "@media (prefers-color-scheme:dark){body{background:#121614;color:#ecf1ed}}",
        "h1{font-size:24px;line-height:1.35;margin:0 0 12px}",
        "h2{font-size:18px;margin:28px 0 8px;color:#2e6b4e}",
        "p{margin:0 0 14px}ul{margin:0 0 14px;padding-left:20px}li{margin:0 0 6px}",
        "table{border-collapse:collapse;width:100%;margin:0 0 16px;font-size:15px}",
        "th,td{border:1px solid rgba(26,31,27,.16);padding:8px 10px;text-align:left}",
        "a{color:#2e6b4e;word-break:break-all}",
        ".meta{font-size:13px;opacity:.65;margin:0 0 20px}",
        "</style></head><body>",
        "<h1>%s</h1>" % escape(report.get("title") or "云端调研报告"),
        "<p class=\"meta\">腾讯云 Hermes Agent · %s</p>" % escape(report.get("generatedAt") or ""),
    ]
    summary = escape(report.get("executiveSummary") or "").strip()
    if summary:
        parts.append("<p>%s</p>" % summary)
    headers = report.get("comparisonHeaders") or []
    rows = report.get("comparisonRows") or []
    if headers and rows:
        parts.append("<table><thead><tr>")
        for header in headers:
            parts.append("<th>%s</th>" % escape(header))
        parts.append("</tr></thead><tbody>")
        for row in rows:
            parts.append("<tr>")
            for cell in list(row) + ["—"] * (len(headers) - len(row)):
                parts.append("<td>%s</td>" % escape(cell))
            parts.append("</tr>")
        parts.append("</tbody></table>")
    for section in report.get("sections") or []:
        if section.get("heading"):
            parts.append("<h2>%s</h2>" % escape(section["heading"]))
        bullets = section.get("bullets") or []
        if bullets:
            parts.append("<ul>")
            for bullet in bullets:
                parts.append("<li>%s</li>" % escape(bullet))
            parts.append("</ul>")
    for key, heading in (("actionItems", "可以立刻做的事"), ("dataGaps", "还没拿到的数据")):
        items = report.get(key) or []
        if items:
            parts.append("<h2>%s</h2><ul>" % heading)
            for item in items:
                parts.append("<li>%s</li>" % escape(item))
            parts.append("</ul>")
    sources = report.get("sources") or []
    if sources:
        parts.append("<h2>来源</h2><ul>")
        for source in sources:
            label = escape(source.get("title") or source.get("url") or "")
            url = escape(source.get("url") or "")
            parts.append("<li><a href=\"%s\">%s</a></li>" % (url, label))
        parts.append("</ul>")
    parts.append("</body></html>")
    return "".join(parts)


# --------------------------------------------------------------------------- #
# HTTP + TLS 传输层
# --------------------------------------------------------------------------- #


class BridgeHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address: tuple[str, int], app: BridgeApp) -> None:
        super().__init__(address, BridgeRequestHandler)
        self.app = app


class BridgeRequestHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "GameMateBridge/" + VERSION
    sys_version = ""

    # 不把凭据写进访问日志
    def log_message(self, fmt: str, *args: Any) -> None:  # noqa: A003
        return

    # -- 动词 ---------------------------------------------------------------

    def do_GET(self) -> None:  # noqa: N802
        self._dispatch("GET")

    def do_POST(self) -> None:  # noqa: N802
        self._dispatch("POST")

    def do_PUT(self) -> None:  # noqa: N802
        self._dispatch("PUT")

    def do_DELETE(self) -> None:  # noqa: N802
        self._dispatch("DELETE")

    # -- 主流程 -------------------------------------------------------------

    def _dispatch(self, method: str) -> None:
        app: BridgeApp = self.server.app  # type: ignore[attr-defined]
        parsed = urllib.parse.urlsplit(self.path)
        query = {
            key: value
            for key, value in urllib.parse.parse_qsl(parsed.query, keep_blank_values=True)
        }
        try:
            body = self._read_body()
        except PayloadTooLarge as error:
            self._respond(Response.json(413, error_payload("payload_too_large", str(error))))
            return

        client_ip = self.client_address[0] if self.client_address else "0.0.0.0"
        headers = {key: value for key, value in self.headers.items()}

        response = app.handle(method, parsed.path, query, headers, body, client_ip)

        if response.headers.get("__stream__") == "1":
            self._stream_chat(app, response)
            return
        self._respond(response)

    def _read_body(self) -> bytes:
        raw_length = self.headers.get("Content-Length")
        if not raw_length:
            return b""
        try:
            length = int(raw_length)
        except (TypeError, ValueError):
            raise BadRequest("Content-Length 不合法") from None
        if length <= 0:
            return b""
        limit = MAX_BACKUP_BYTES + 4096
        if length > limit:
            raise PayloadTooLarge(length, limit)
        chunks: list[bytes] = []
        remaining = length
        while remaining > 0:
            chunk = self.rfile.read(min(remaining, 65536))
            if not chunk:
                break
            chunks.append(chunk)
            remaining -= len(chunk)
        return b"".join(chunks)

    def _respond(self, response: Response) -> None:
        self.send_response(response.status)
        for key, value in response.headers.items():
            if key.startswith("__"):
                continue
            self.send_header(key, value)
        self.send_header("Content-Length", str(len(response.body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if response.body:
            self.wfile.write(response.body)

    def _stream_chat(self, app: BridgeApp, response: Response) -> None:
        try:
            messages = json.loads(response.headers.get("__messages__") or "[]")
        except ValueError:
            messages = []
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.send_header("X-Accel-Buffering", "no")
        self.end_headers()
        self.close_connection = True
        try:
            for chunk in app.chat_stream_chunks(messages):
                self.wfile.write(b"data: " + json_bytes({"delta": chunk}) + b"\n\n")
                self.wfile.flush()
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        except _BackendUnavailable as error:
            payload = {"error": {"code": "backend_unavailable", "message": str(error)}}
            self.wfile.write(b"data: " + json_bytes(payload) + b"\n\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            return


def create_server(config: BridgeConfig, app: BridgeApp | None = None) -> BridgeHTTPServer:
    """构建 TLS 服务端。调用方负责 `serve_forever()` 与 `shutdown()`。"""
    problems = validate_config(config)
    if problems:
        raise RuntimeError("；".join(problems))

    bridge_app = app or BridgeApp(config)
    httpd = BridgeHTTPServer((config.host, int(config.port)), bridge_app)

    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.options |= ssl.OP_NO_SSLv2 | ssl.OP_NO_SSLv3 | ssl.OP_NO_TLSv1 | ssl.OP_NO_TLSv1_1
    context.load_cert_chain(certfile=config.cert_file, keyfile=config.key_file)
    httpd.socket = context.wrap_socket(httpd.socket, server_side=True)
    return httpd


def cert_fingerprint_sha256(cert_file: str) -> str:
    """标准 64 位小写 hex 指纹（与 iOS 端 `CryptoKit.SHA256` 口径一致：对 DER 求摘要）。"""
    with open(cert_file, "rb") as handle:
        pem = handle.read()
    try:
        der = ssl.PEM_cert_to_DER_cert(pem.decode("ascii"))
    except (ValueError, UnicodeDecodeError) as error:
        raise RuntimeError("证书不是 PEM 格式") from error
    return hashlib.sha256(der).hexdigest()


# --------------------------------------------------------------------------- #
# CLI
# --------------------------------------------------------------------------- #


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="bridge_server.py",
        description="GameMate Hermes Bridge —— 纯公网 IP + 自签证书指纹 Pinning 的加密网关",
    )
    parser.add_argument("--config", default=None, help="config.env 路径（默认 /etc/gamemate-bridge/config.env）")
    parser.add_argument("--host", default=None, help="监听地址（默认 0.0.0.0）")
    parser.add_argument("--port", type=int, default=None, help="监听端口（默认 %d）" % DEFAULT_PORT)
    parser.add_argument("--cert", default=None, help="证书 PEM")
    parser.add_argument("--key", default=None, help="私钥 PEM")
    parser.add_argument("--data-dir", default=None, help="数据目录（任务 / 备份 / 简报）")
    parser.add_argument("--hermes-url", default=None, help="本机 Hermes Gateway 地址")
    parser.add_argument("--hermes-bin", default=None, help="hermes CLI 可执行文件")
    parser.add_argument("--print-fingerprint", metavar="CERT", default=None, help="只打印证书 SHA-256 指纹后退出")
    parser.add_argument("--check", action="store_true", help="只做配置自检，不启动服务")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)

    if args.print_fingerprint:
        print(cert_fingerprint_sha256(args.print_fingerprint))
        return 0

    config = load_config(args.config)
    if args.host:
        config.host = args.host
    if args.port:
        config.port = int(args.port)
    if args.cert:
        config.cert_file = args.cert
    if args.key:
        config.key_file = args.key
    if args.data_dir:
        config.data_dir = args.data_dir
        config.briefing_dir = os.path.join(args.data_dir, "briefings")
    if args.hermes_url:
        config.hermes_url = args.hermes_url
    if args.hermes_bin:
        config.hermes_bin = args.hermes_bin

    problems = validate_config(config)
    if problems:
        for problem in problems:
            log("配置问题：" + problem)
        return 2
    if args.check:
        log("配置自检通过（%s:%d）" % (config.host, config.port))
        return 0

    httpd = create_server(config)
    host, port = httpd.socket.getsockname()[:2]
    log("已启动 https://%s:%d（TLS 1.2+）" % (host, port))
    log("证书指纹 SHA-256：%s" % cert_fingerprint_sha256(config.cert_file))
    try:
        httpd.serve_forever(poll_interval=0.2)
    except KeyboardInterrupt:
        log("收到中断信号，正在退出")
    finally:
        httpd.shutdown()
        httpd.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())