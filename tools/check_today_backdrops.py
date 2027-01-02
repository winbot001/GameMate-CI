#!/usr/bin/env python3
"""Self-check for the "Today" page time-of-day backdrops.

Verifies, without Xcode:
  * all six PNG files exist under GameMate/Assets.xcassets/<Name>.imageset;
  * each PNG has the PNG signature and is 1206 x 2622 px, < 1.5 MB;
  * each Contents.json lists one Any (light) and one Dark appearance image;
  * the Swift side maps TodayPeriod -> the same asset names and asks
    `TodayPeriodAsset.image(for:dark:)` before falling back to the procedural renderer.

Exit code 0 when everything passes.
"""
from __future__ import annotations

import json
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "GameMate", "Assets.xcassets")
EXPECTED = {
    "morning": "TodayMorning",
    "noon": "TodayNoon",
    "evening": "TodayEvening",
}
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
EXPECTED_SIZE = (1206, 2622)
MAX_BYTES = 1_500_000


def check_png(path: str) -> tuple[int, int, int]:
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:8] != PNG_SIGNATURE:
        raise AssertionError(f"{path}: not a PNG")
    width, height = struct.unpack(">II", data[16:24])
    if (width, height) != EXPECTED_SIZE:
        raise AssertionError(f"{path}: size {width}x{height}, expected {EXPECTED_SIZE}")
    if len(data) >= MAX_BYTES:
        raise AssertionError(f"{path}: {len(data):,} bytes >= {MAX_BYTES:,}")
    return width, height, len(data)


def check_imageset(asset_name: str) -> list[tuple[str, int, int, int]]:
    folder = os.path.join(ASSETS, f"{asset_name}.imageset")
    contents_path = os.path.join(folder, "Contents.json")
    if not os.path.isfile(contents_path):
        raise AssertionError(f"missing {contents_path}")
    with open(contents_path, encoding="utf-8") as fh:
        contents = json.load(fh)
    images = contents.get("images", [])
    if len(images) != 2:
        raise AssertionError(f"{asset_name}: expected 2 images, got {len(images)}")
    light = next((i for i in images if "appearances" not in i), None)
    dark = next(
        (
            i
            for i in images
            if (i.get("appearances") or [{}])[0].get("appearance") == "luminosity"
            and (i.get("appearances") or [{}])[0].get("value") == "dark"
        ),
        None,
    )
    if light is None or dark is None:
        raise AssertionError(f"{asset_name}: needs one Any (light) and one luminosity/dark image")
    rows = []
    for item in (light, dark):
        if item.get("idiom") != "universal":
            raise AssertionError(f"{asset_name}: idiom must be universal")
        path = os.path.join(folder, item["filename"])
        if not os.path.isfile(path):
            raise AssertionError(f"{asset_name}: missing file {item['filename']}")
        w, h, n = check_png(path)
        rows.append((item["filename"], w, h, n))
    return rows


def check_swift_wiring() -> None:
    period_swift = os.path.join(ROOT, "GameMate", "Core", "TodayPeriod.swift")
    theme_swift = os.path.join(ROOT, "GameMate", "Core", "MistTheme.swift")
    with open(period_swift, encoding="utf-8") as fh:
        period_code = fh.read()
    with open(theme_swift, encoding="utf-8") as fh:
        theme_code = fh.read()
    for period, asset_name in EXPECTED.items():
        if f'"{asset_name}"' not in period_code:
            raise AssertionError(f"TodayPeriod.swift: assetName for {period} should be {asset_name}")
        if f'case .{period}:' not in period_code:
            raise AssertionError(f"TodayPeriod.swift: missing case {period}")
    if "TodayPeriodAsset.image(for: period, dark: dark)" not in theme_code:
        raise AssertionError("MistTheme.swift: MistBackdrop should prefer TodayPeriodAsset.image(for:dark:)")
    home_swift = os.path.join(ROOT, "GameMate", "Views", "MistHomeView.swift")
    with open(home_swift, encoding="utf-8") as fh:
        home_code = fh.read()
    if "MistBackdrop(style: .front, period: todayPeriod)" not in home_code:
        raise AssertionError("MistHomeView.swift: today backdrop should pass period: todayPeriod")


def main() -> int:
    failures = 0
    total = 0
    for period, asset_name in EXPECTED.items():
        try:
            rows = check_imageset(asset_name)
        except AssertionError as exc:
            print(f"FAIL {asset_name}: {exc}")
            failures += 1
            continue
        print(f"OK   {asset_name}.imageset ({period})")
        for filename, w, h, n in rows:
            total += n
            print(f"       {filename}: {w}x{h}, {n:,} bytes ({n / 1024 / 1024:.2f} MB)")
    try:
        check_swift_wiring()
        print("OK   Swift wiring: TodayPeriod.assetName -> TodayPeriodAsset.image -> MistBackdrop(.front, period:)")
    except AssertionError as exc:
        print(f"FAIL wiring: {exc}")
        failures += 1
    if failures == 0:
        print(f"ALL CHECKS PASSED ({total:,} bytes across {len(EXPECTED) * 2} PNGs)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
