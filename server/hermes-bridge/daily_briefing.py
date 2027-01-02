#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""GameMate 云端每日简报 —— 供 `gamemate-briefing.timer` / Cron 调用的轻量入口。

做的事情只有三件：

1. 读 `/etc/gamemate-bridge/config.env`（和 `bridge_server.py` 用同一份配置）；
2. 让本机 Hermes Agent 联网生成当天的主题简报；
3. 写进网关的简报目录，手机端 `CloudBriefingSync` 回前台时按 `since` 拉走。

单独跑：
    python3 daily_briefing.py --topic "GitHub 涨星" --topic "AI 编程要闻"

`systemd` 里跑：见 `install.sh` 生成的 `gamemate-briefing.service`。
"""

from __future__ import annotations

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bridge_server as bridge  # noqa: E402  - 同目录单文件复用，避免重复实现

DEFAULT_TOPICS = ("今日干货",)
MAX_TOPICS = 6


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="daily_briefing.py",
        description="让本机 Hermes Agent 生成当日主题简报并写进网关简报目录",
    )
    parser.add_argument("--config", default=None, help="config.env 路径")
    parser.add_argument(
        "--topic",
        action="append",
        default=None,
        help="简报主题，可重复多次（默认「今日干货」）",
    )
    parser.add_argument("--data-dir", default=None, help="数据目录（简报会写到 <data-dir>/briefings）")
    parser.add_argument("--hermes-url", default=None, help="本机 Hermes Gateway 地址")
    parser.add_argument("--hermes-bin", default=None, help="hermes CLI 可执行文件")
    parser.add_argument("--dry-run", action="store_true", help="只打印，不落盘")
    parser.add_argument("--check", action="store_true", help="只做配置自检，不生成")
    return parser


def resolved_topics(raw: list[str] | None) -> list[str]:
    """去空白、去重、限量，保证定时器不会一次把 Hermes 打爆。"""
    candidates = raw or list(DEFAULT_TOPICS)
    result: list[str] = []
    seen: set[str] = set()
    for item in candidates:
        text = (item or "").strip()
        if not text:
            continue
        key = text.lower()
        if key in seen:
            continue
        seen.add(key)
        result.append(text)
        if len(result) >= MAX_TOPICS:
            break
    return result or list(DEFAULT_TOPICS)


def generate(config: bridge.BridgeConfig, topics: list[str], dry_run: bool = False) -> int:
    """生成并写入简报。返回成功写入的条数（失败主题打印原因后跳过）。"""
    backend = bridge.HermesBackend(
        gateway_url=config.hermes_url,
        cli_bin=config.hermes_bin,
    )
    store = bridge.BriefingStore(config.resolved_briefing_dir)
    written = 0
    for topic in topics:
        try:
            item = bridge.generate_briefing(backend, topic)
        except Exception as error:  # noqa: BLE001 - 定时任务里不因为一个主题挂掉整轮
            bridge.log("简报「%s」生成失败：%s" % (topic, type(error).__name__))
            continue
        if dry_run:
            print(bridge.json_bytes(item).decode("utf-8"))
            written += 1
            continue
        try:
            store.write(item)
        except OSError as error:
            bridge.log("简报「%s」写盘失败：%s" % (topic, error))
            continue
        bridge.log("简报「%s」已写入（%s）" % (topic, item["generatedAt"]))
        written += 1
    return written


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)

    config = bridge.load_config(args.config)
    if args.data_dir:
        config.data_dir = args.data_dir
        config.briefing_dir = os.path.join(args.data_dir, "briefings")
    if args.hermes_url:
        config.hermes_url = args.hermes_url
    if args.hermes_bin:
        config.hermes_bin = args.hermes_bin

    if args.check:
        problems = bridge.validate_config(config)
        if problems:
            for problem in problems:
                bridge.log("配置问题：" + problem)
            return 2
        bridge.log("配置自检通过")
        return 0

    config.ensure_dirs()
    topics = resolved_topics(args.topic)
    written = generate(config, topics, dry_run=args.dry_run)
    if written == 0:
        bridge.log("这一轮没有生成任何简报")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())