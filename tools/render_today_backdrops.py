#!/usr/bin/env python3
"""Render the six "Today" page time-of-day backdrops (morning / noon / evening x light / dark).

These PNGs are the real-image assets consumed by `MistBackdrop` through
`TodayPeriodAsset` (`TodayMorning`, `TodayNoon`, `TodayEvening` imagesets,
Any + Dark appearance). The Swift code already prefers them when present and
falls back to the procedural renderer (`TodayBackdropTone`) when they are missing.

Usage:
    python tools/render_today_backdrops.py                # write into GameMate/Assets.xcassets + preview
    python tools/render_today_backdrops.py --out <dir>    # write flat PNGs into <dir> for inspection
    python tools/render_today_backdrops.py --only morning --scheme light

Requires Python 3.10+, numpy and Pillow.
"""
from __future__ import annotations

import argparse
import json
import math
import os
from dataclasses import dataclass, field
from typing import Sequence

import numpy as np
from PIL import Image, ImageDraw

W, H = 1206, 2622
HORIZON = 0.378  # fraction of H; matches the MistBackdropRenderer stage (755 / 2000)
TAU = math.pi * 2.0
# LSB dither amplitude for 8-bit output (0 disables). Kept modest so PNG stays compact.
DITHER_AMPLITUDE = 0.5


# --------------------------------------------------------------------------- #
# Colour / math helpers
# --------------------------------------------------------------------------- #

def rgb(hex_value: int) -> np.ndarray:
    return np.array(
        [(hex_value >> 16) & 0xFF, (hex_value >> 8) & 0xFF, hex_value & 0xFF],
        dtype=np.float32,
    ) / 255.0


def clamp01(x: np.ndarray) -> np.ndarray:
    return np.clip(x, 0.0, 1.0)


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    if edge0 == edge1:
        return (x >= edge1).astype(np.float32)
    t = clamp01((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def vertical_stops(stops: Sequence[tuple[float, int]], v: np.ndarray) -> np.ndarray:
    """Interpolate a vertical gradient; stops are (v_fraction, hex). Returns (H, 1, 3)."""
    ts = np.array([s[0] for s in stops], dtype=np.float32)
    cs = np.stack([rgb(s[1]) for s in stops], axis=0)
    flat = v[:, 0]
    return np.stack([np.interp(flat, ts, cs[:, c]) for c in range(3)], axis=-1)[:, None, :].astype(np.float32)


def overlay(img: np.ndarray, color: np.ndarray, alpha: np.ndarray) -> None:
    """Normal alpha composite in place. color (3,) or (H,W,3); alpha (H,W)."""
    a = alpha[..., None] if alpha.ndim == 2 else alpha
    c = color[None, None, :] if color.ndim == 1 else color
    img[...] = img * (1.0 - a) + c * a


def screen(img: np.ndarray, color: np.ndarray, alpha: np.ndarray) -> None:
    """Screen-blend a light colour in place."""
    a = alpha[..., None] if alpha.ndim == 2 else alpha
    c = color[None, None, :] if color.ndim == 1 else color
    img[...] = 1.0 - (1.0 - img) * (1.0 - c * a)


def radial_falloff(X: np.ndarray, Y: np.ndarray, cx: float, cy: float, radius: float, power: float = 2.0) -> np.ndarray:
    d = np.sqrt((X - cx) ** 2 + (Y - cy) ** 2)
    t = clamp01(d / max(radius, 1e-6))
    return (1.0 - t) ** power


# --------------------------------------------------------------------------- #
# Scene configuration
# --------------------------------------------------------------------------- #

@dataclass
class SunConfig:
    u: float
    v: float
    radius: float
    core: int
    glow: int
    glow_radius: float
    glow_strength: float = 0.85
    halo: int = 0xFFFFFF
    halo_strength: float = 0.35
    halo_radius: float = 0.0
    crescent: bool = False
    crescent_shift: tuple[float, float] = (-0.34, -0.10)
    crescent_scale: float = 0.90


@dataclass
class Cloud:
    u: float
    v: float
    width: float
    height: float
    color: int
    alpha: float
    seed: int = 1


@dataclass
class Ridge:
    top: int
    bottom: int
    haze: int
    haze_alpha: float = 0.45


@dataclass
class Mist:
    after_band: int
    v: float
    thickness: float
    color: int
    alpha: float
    freq: float = 1.3
    phase: float = 0.0


@dataclass
class WhaleConfig:
    u: float
    waterline_v: float
    scale: float
    color: int
    alpha: float
    rings: bool = True


@dataclass
class SceneConfig:
    name: str
    period: str
    dark: bool
    sky: list
    sun: SunConfig
    ridges: list
    lake: list
    reflection: int
    reflection_strength: float
    shimmer: int
    shimmer_strength: float
    depth_color: int
    depth_scale: float
    bottom_shade: int
    bottom_shade_alpha: float
    left_shade: int = 0x0E1F36
    left_shade_alpha: float = 0.0
    clouds: list = field(default_factory=list)
    mists: list = field(default_factory=list)
    stars: int = 0
    star_color: int = 0xEAF3FF
    star_brightness: float = 0.85
    star_max_v: float = 0.34
    star_seed: int = 7
    whale: object = None
    seed: int = 1


# --------------------------------------------------------------------------- #
# Layers
# --------------------------------------------------------------------------- #

def draw_sky(img: np.ndarray, cfg: SceneConfig, v: np.ndarray) -> None:
    stops = [(t * HORIZON, hx) for t, hx in cfg.sky]
    stops[-1] = (HORIZON, stops[-1][1])
    img[...] = vertical_stops(stops, v)


def draw_stars(img: np.ndarray, cfg: SceneConfig, u: np.ndarray, v: np.ndarray) -> None:
    if cfg.stars <= 0:
        return
    rng = np.random.default_rng(cfg.star_seed)
    layer = np.zeros((H, W), dtype=np.float32)
    for i in range(cfg.stars):
        sv = (rng.random() ** 0.75) * cfg.star_max_v
        su = rng.random()
        cx, cy = su * W, sv * H
        bright = rng.uniform(0.25, 1.0) ** 2.2
        sigma = rng.uniform(0.65, 1.65) + (0.5 if bright > 0.65 else 0.0)
        rad = int(math.ceil(sigma * 4.0))
        x0, x1 = max(0, int(cx) - rad), min(W, int(cx) + rad + 1)
        y0, y1 = max(0, int(cy) - rad), min(H, int(cy) + rad + 1)
        if x0 >= x1 or y0 >= y1:
            continue
        yy = np.arange(y0, y1, dtype=np.float32)[:, None] - cy
        xx = np.arange(x0, x1, dtype=np.float32)[None, :] - cx
        blob = np.exp(-(xx * xx + yy * yy) / (2.0 * sigma * sigma)) * bright
        layer[y0:y1, x0:x1] += blob
        if bright > 0.78 and i % 3 == 0:
            arm_x = np.exp(-(xx * xx) / (2.0 * (sigma * 5.0) ** 2)) * np.exp(-(yy * yy) / (2.0 * (sigma * 0.7) ** 2))
            arm_y = np.exp(-(yy * yy) / (2.0 * (sigma * 5.0) ** 2)) * np.exp(-(xx * xx) / (2.0 * (sigma * 0.7) ** 2))
            layer[y0:y1, x0:x1] += (arm_x + arm_y) * bright * 0.38
    fade = 1.0 - smoothstep(cfg.star_max_v * 0.55, cfg.star_max_v + 0.025, v)
    layer = np.clip(layer * fade, 0.0, 1.25)
    screen(img, rgb(cfg.star_color), layer * cfg.star_brightness)


def draw_clouds(img: np.ndarray, cfg: SceneConfig, X: np.ndarray, Y: np.ndarray, v: np.ndarray) -> None:
    for cloud in cfg.clouds:
        rng = np.random.default_rng(cloud.seed * 7919 + 13)
        mask = np.zeros((H, W), dtype=np.float32)
        puffs = 7
        for p in range(puffs):
            t = (p + 0.5) / puffs
            cx = cloud.u * W + (t - 0.5) * cloud.width * W * 0.88
            arch = math.sin(t * math.pi)
            cy = cloud.v * H - arch * cloud.height * H * rng.uniform(0.15, 0.4)
            rx = cloud.width * W * rng.uniform(0.14, 0.25)
            ry = cloud.height * H * rng.uniform(0.28, 0.58) * (0.55 + 0.45 * arch)
            w = rng.uniform(0.55, 1.0)
            dx = (X - cx) / rx
            dy = (Y - cy) / ry
            mask += w * np.exp(-(dx * dx + dy * dy) * 1.6)
        mask = np.tanh(mask * 1.4) * 0.78
        mask = np.clip(mask, 0.0, 1.0) * cloud.alpha
        mask *= smoothstep(0.02, 0.10, v)
        overlay(img, rgb(cloud.color), mask)


def draw_sun(img: np.ndarray, cfg: SceneConfig, X: np.ndarray, Y: np.ndarray) -> None:
    s = cfg.sun
    cx, cy = s.u * W, s.v * H
    d = np.sqrt((X - cx) ** 2 + (Y - cy) ** 2)
    halo_r = s.halo_radius if s.halo_radius > 0 else s.radius * 2.6
    # Soft halo: screen for an airy luminous veil
    screen(img, rgb(s.halo), radial_falloff(X, Y, cx, cy, halo_r, 2.4) * s.halo_strength)
    # Warm glow around the disc: alpha composite so it reads on bright daytime skies too
    glow_a = radial_falloff(X, Y, cx, cy, s.glow_radius, 2.6) * s.glow_strength
    overlay(img, rgb(s.glow), np.clip(glow_a, 0.0, 1.0))
    # Tight bright corona hugging the disc
    inner = np.exp(-(d / (s.radius * 2.4)) ** 2) * 0.72
    overlay(img, rgb(s.core), inner)
    edge = clamp01((s.radius - d) / 1.4 + 0.5)
    if s.crescent:
        cut_cx = cx + s.crescent_shift[0] * s.radius
        cut_cy = cy + s.crescent_shift[1] * s.radius
        dc = np.sqrt((X - cut_cx) ** 2 + (Y - cut_cy) ** 2)
        cut = clamp01((s.radius * s.crescent_scale - dc) / 1.4 + 0.5)
        disc = edge * (1.0 - cut)
        limb = edge * (1.0 - disc) * 0.18
        overlay(img, rgb(s.glow), limb)
    else:
        disc = edge
    core = rgb(s.core)
    r = clamp01(d / max(s.radius, 1.0))
    # Almost flat luminous disc, only the faintest limb falloff; plus a thin bright rim
    highlight = 1.0 - 0.035 * r ** 3
    disc_color = np.clip(core[None, None, :] * highlight[..., None] + 0.02, 0.0, 1.0)
    overlay(img, disc_color, disc)
    if not s.crescent:
        rim = np.exp(-((r - 0.985) / 0.035) ** 2) * 0.35
        screen(img, core, rim * edge)


def ridge_height(band: int, u: np.ndarray) -> np.ndarray:
    """Mountain ridge height (fraction of H) for band 0 (farthest) .. 5 (nearest)."""
    sx = u * 1000.0
    base = 0.140 + band * 0.0440 + np.clip(u / 0.73, 0.0, 1.0) * (0.1125 - 0.018 * band)
    rise = (
        np.sin(sx / 114.0 + band * 2.1) * 0.0160
        + np.cos(sx / 58.0 + band) * 0.0050
        + np.sin(sx / 21.0 + band * 0.6) * 0.0020
    )
    fine = np.sin(sx / 13.0 + band * 3.3) * 0.0022 + np.sin(sx / 7.3 + band * 1.7) * 0.0010
    return base + rise + fine


def draw_ridges(img: np.ndarray, cfg: SceneConfig, u: np.ndarray, v: np.ndarray) -> None:
    for b, ridge in enumerate(cfg.ridges):
        ry = ridge_height(b, u)
        d_px = (v - ry) * H
        mask = clamp01(d_px / 1.5 + 0.5)
        span = np.maximum(HORIZON - ry, 1e-4)
        rel = clamp01((v - ry) / span)
        top = rgb(ridge.top)
        bottom = rgb(ridge.bottom)
        col = top[None, None, :] * (1.0 - rel[..., None]) + bottom[None, None, :] * rel[..., None]
        haze_mix = smoothstep(HORIZON - 0.085, HORIZON + 0.002, v) * ridge.haze_alpha
        haze_col = rgb(ridge.haze)
        col = col * (1.0 - haze_mix[..., None]) + haze_col[None, None, :] * haze_mix[..., None]
        rim = np.exp(-np.maximum(d_px, 0.0) / 2.6) * 0.10
        rim_col = rgb(cfg.reflection)
        col = col * (1.0 - rim[..., None]) + rim_col[None, None, :] * rim[..., None]
        overlay(img, col, mask)
        for mist in cfg.mists:
            if mist.after_band == b:
                wave = 0.62 + 0.38 * np.sin(u * TAU * mist.freq + mist.phase) * np.cos(u * TAU * mist.freq * 0.43 + mist.phase * 1.7)
                wave = np.clip(wave, 0.0, 1.0)
                a = mist.alpha * np.exp(-((v - mist.v) / mist.thickness) ** 2) * wave
                overlay(img, rgb(mist.color), a)


def make_whale_tail_mask(cfg: WhaleConfig) -> np.ndarray:
    """Antialiased whale-tail silhouette rising out of the lake."""
    ss = 2
    w, h = W * ss, H * ss
    mask = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(mask)

    def bez(p0, p1, p2, p3, n=18):
        pts = []
        for i in range(n + 1):
            t = i / n
            mt = 1 - t
            x = mt**3 * p0[0] + 3 * mt**2 * t * p1[0] + 3 * mt * t**2 * p2[0] + t**3 * p3[0]
            y = mt**3 * p0[1] + 3 * mt**2 * t * p1[1] + 3 * mt * t**2 * p2[1] + t**3 * p3[1]
            pts.append((x, y))
        return pts

    pts = []
    pts += bez((-0.10, 0.00), (-0.14, 0.18), (-0.24, 0.32), (-0.46, 0.72))
    pts += bez((-0.46, 0.72), (-0.54, 0.82), (-0.55, 0.94), (-0.50, 1.00))
    pts += bez((-0.50, 1.00), (-0.34, 1.02), (-0.12, 0.88), (0.00, 0.60))
    pts += bez((0.00, 0.60), (0.12, 0.88), (0.34, 1.02), (0.50, 1.00))
    pts += bez((0.50, 1.00), (0.55, 0.94), (0.54, 0.82), (0.46, 0.72))
    pts += bez((0.46, 0.72), (0.24, 0.32), (0.14, 0.18), (0.10, 0.00))
    pts += [(0.10, -0.05), (-0.10, -0.05)]

    cx, cy = cfg.u * W, cfg.waterline_v * H
    poly = [((cx + px * cfg.scale) * ss, (cy - py * cfg.scale) * ss) for px, py in pts]
    draw.polygon(poly, fill=255)
    mask = mask.resize((W, H), Image.Resampling.LANCZOS)
    return np.asarray(mask, dtype=np.float32) / 255.0


def draw_lake(img: np.ndarray, cfg: SceneConfig, X: np.ndarray, Y: np.ndarray, u: np.ndarray, v: np.ndarray, rng: np.random.Generator) -> None:
    lake_mask = clamp01((v - HORIZON) * H / 1.6 + 0.5)
    depth = clamp01((v - HORIZON) / (1.0 - HORIZON))
    stops = [(t * (1.0 - HORIZON) + HORIZON, hx) for t, hx in cfg.lake]
    base = vertical_stops(stops, v)
    lake = np.broadcast_to(base, (H, W, 3)).astype(np.float32).copy()

    hz = np.exp(-((v - HORIZON) / 0.012) ** 2) * 0.30
    overlay(lake, rgb(cfg.reflection), np.broadcast_to(hz, (H, W)))

    sun_u = cfg.sun.u
    sigma_x = 0.035 + 0.095 * depth
    refl = np.exp(-((u - sun_u) ** 2) / (2.0 * sigma_x ** 2)) * np.exp(-(v - HORIZON) / 0.30)
    screen(lake, rgb(cfg.reflection), refl * cfg.reflection_strength * 0.65)

    streak_layer = np.zeros((H, W), dtype=np.float32)
    for _ in range(520):
        dy = (rng.random() ** 1.7) * 0.52
        yy = (HORIZON + dy) * H
        if yy >= H:
            continue
        sx = 0.035 + 0.10 * dy
        cx = sun_u * W + rng.normal(0.0, sx * 0.50) * W
        half_w = rng.uniform(5.0, 48.0) * (0.45 + dy * 2.4) * (W / 1206.0)
        half_h = rng.uniform(0.9, 3.0) * (0.55 + dy * 2.6) * (H / 2622.0)
        strength = rng.uniform(0.08, 0.42) * math.exp(-dy / 0.32) + 0.02
        x0, x1 = max(0, int(cx - half_w * 2.2)), min(W, int(cx + half_w * 2.2) + 1)
        y0, y1 = max(0, int(yy - half_h * 2.2)), min(H, int(yy + half_h * 2.2) + 1)
        if x0 >= x1 or y0 >= y1:
            continue
        xs = (np.arange(x0, x1, dtype=np.float32)[None, :] - cx) / max(half_w, 1.0)
        ys = (np.arange(y0, y1, dtype=np.float32)[:, None] - yy) / max(half_h, 1.0)
        streak_layer[y0:y1, x0:x1] += strength * np.exp(-0.5 * (xs * xs + ys * ys))

    for _ in range(420):
        dy = rng.random() ** 2.2 * 0.60
        yy = (HORIZON + 0.008 + dy) * H
        if yy >= H - 2:
            continue
        cx = rng.uniform(-0.05, 1.05) * W
        half_w = rng.uniform(8.0, 90.0) * (0.5 + dy * 2.0) * (W / 1206.0)
        half_h = rng.uniform(0.7, 2.2) * (0.6 + dy * 2.0) * (H / 2622.0)
        strength = rng.uniform(0.03, 0.20) * math.exp(-dy / 0.45)
        x0, x1 = max(0, int(cx - half_w * 2.0)), min(W, int(cx + half_w * 2.0) + 1)
        y0, y1 = max(0, int(yy - half_h * 2.5)), min(H, int(yy + half_h * 2.5) + 1)
        if x0 >= x1 or y0 >= y1:
            continue
        xs = (np.arange(x0, x1, dtype=np.float32)[None, :] - cx) / max(half_w, 1.0)
        ys = (np.arange(y0, y1, dtype=np.float32)[:, None] - yy) / max(half_h, 1.0)
        streak_layer[y0:y1, x0:x1] += strength * np.exp(-0.5 * (xs * xs + ys * ys))
    streak_layer = np.clip(streak_layer, 0.0, 1.0) * lake_mask
    screen(lake, rgb(cfg.reflection), streak_layer * cfg.reflection_strength)

    ripple = (
        np.sin(u * TAU * 3.1 + v * TAU * 8.5) * 0.5
        + np.sin(u * TAU * 7.3 - v * TAU * 13.0 + 1.3) * 0.3
        + np.sin(u * TAU * 13.7 + v * TAU * 21.0 + 0.6) * 0.2
    )
    lake += ripple[..., None] * (0.018 + 0.012 * depth[..., None])
    lake = np.clip(lake, 0.0, 1.0)

    if cfg.whale is not None:
        whale = cfg.whale
        wy = whale.waterline_v * H
        wx = whale.u * W
        mask = make_whale_tail_mask(whale)
        fade = 1.0 - smoothstep(wy + 2.0, wy + 10.0, Y)
        overlay(lake, rgb(whale.color), mask * fade * whale.alpha)
        if whale.rings:
            rings = np.zeros((H, W), dtype=np.float32)
            for k in range(4):
                rx = whale.scale * (0.42 + k * 0.30)
                ry = rx * 0.20
                r = np.sqrt(((X - wx) / rx) ** 2 + ((Y - (wy + ry * 0.9)) / ry) ** 2)
                ring = np.exp(-((r - 1.0) / 0.085) ** 2)
                rings += ring * (0.55 ** k)
            rings *= clamp01((v - HORIZON) * H / 8.0)
            screen(lake, rgb(cfg.reflection), rings * whale.alpha * 0.45)

    overlay(img, lake, lake_mask)


def draw_post(img: np.ndarray, cfg: SceneConfig, u: np.ndarray, v: np.ndarray) -> None:
    start, end = 0.090, 0.625
    t = clamp01((v - start) / (end - start))
    alpha = np.interp(t[:, 0], [0.0, 0.22, 0.65, 1.0], [0.0, 0.20, 0.46, 0.0])[:, None, None]
    alpha = np.broadcast_to(alpha, (H, W, 1)).astype(np.float32) * cfg.depth_scale
    overlay(img, rgb(cfg.depth_color), alpha)

    if cfg.left_shade_alpha > 0:
        left = (1.0 - smoothstep(0.0, 0.62, u)) * cfg.left_shade_alpha * (1.0 - smoothstep(HORIZON + 0.04, HORIZON + 0.14, v))
        overlay(img, rgb(cfg.left_shade), left)

    bottom = smoothstep(0.80, 1.0, v) * cfg.bottom_shade_alpha
    overlay(img, rgb(cfg.bottom_shade), bottom)

    d = np.sqrt(((u - 0.5) * 1.15) ** 2 + ((v - 0.42) * 0.95) ** 2)
    vig = smoothstep(0.55, 1.05, d) * (0.10 if cfg.dark else 0.05)
    overlay(img, rgb(0x061120 if cfg.dark else 0x1B3350), vig)


def render(cfg: SceneConfig) -> Image.Image:
    X, Y = np.meshgrid(np.arange(W, dtype=np.float32), np.arange(H, dtype=np.float32))
    u = np.arange(W, dtype=np.float32)[None, :] / W
    v = np.arange(H, dtype=np.float32)[:, None] / H
    rng = np.random.default_rng(cfg.seed)

    img = np.zeros((H, W, 3), dtype=np.float32)
    draw_sky(img, cfg, v)
    draw_stars(img, cfg, u, v)
    draw_sun(img, cfg, X, Y)
    draw_clouds(img, cfg, X, Y, v)
    draw_ridges(img, cfg, u, v)
    draw_lake(img, cfg, X, Y, u, v, rng)
    draw_post(img, cfg, u, v)

    noise = np.random.default_rng(cfg.seed + 991).uniform(-0.5, 0.5, size=(H, W, 1)).astype(np.float32)
    noise *= DITHER_AMPLITUDE
    out = np.clip(img * 255.0 + noise + 0.5, 0.0, 255.0).astype(np.uint8)
    return Image.fromarray(out, "RGB")


# --------------------------------------------------------------------------- #
# Palettes
# --------------------------------------------------------------------------- #

def build_scenes() -> dict:
    scenes = {}

    # MORNING LIGHT
    scenes[("morning", False)] = SceneConfig(
        name="TodayMorning-Light", period="morning", dark=False, seed=101,
        sky=[(0.0, 0xA8DAEE), (0.42, 0xD6EBEF), (0.72, 0xFCE8D0), (1.0, 0xF9C4A0)],
        sun=SunConfig(u=0.755, v=0.238, radius=52, core=0xFFF9E8, glow=0xFFC98C, glow_radius=500,
                      glow_strength=0.88, halo=0xFFF2DC, halo_strength=0.46, halo_radius=210),
        ridges=[
            Ridge(0x9FB2D2, 0xC9C4D2, 0xF6D9C8, 0.70),
            Ridge(0x8AA0C6, 0xB6ABBE, 0xF3D2C4, 0.66),
            Ridge(0x738DB8, 0x9599B8, 0xEBC7C0, 0.62),
            Ridge(0x5B77A3, 0x7A88AC, 0xDDB9BA, 0.56),
            Ridge(0x44618C, 0x60789E, 0xC8A9B2, 0.50),
            Ridge(0x2F4A6C, 0x446389, 0xA7A0B4, 0.42),
        ],
        clouds=[
            Cloud(u=0.25, v=0.175, width=0.42, height=0.040, color=0xFFF4EA, alpha=0.55, seed=2),
            Cloud(u=0.62, v=0.115, width=0.30, height=0.026, color=0xFFEEDC, alpha=0.38, seed=4),
        ],
        mists=[
            Mist(after_band=0, v=0.292, thickness=0.018, color=0xFFEADB, alpha=0.42, freq=1.1, phase=0.4),
            Mist(after_band=2, v=0.336, thickness=0.016, color=0xFFE4D2, alpha=0.34, freq=1.7, phase=1.9),
            Mist(after_band=4, v=0.366, thickness=0.012, color=0xFFEBDD, alpha=0.22, freq=2.3, phase=2.6),
        ],
        lake=[(0.0, 0xF0C6B0), (0.14, 0xC2D3D9), (0.42, 0x9FC3D6), (1.0, 0x5E8AA8)],
        reflection=0xFFE7C2, reflection_strength=0.88, shimmer=0xFFF1DA, shimmer_strength=0.6,
        depth_color=0x16314F, depth_scale=1.34,
        bottom_shade=0x18324E, bottom_shade_alpha=0.16,
        left_shade=0x1B3350, left_shade_alpha=0.10,
        whale=WhaleConfig(u=0.215, waterline_v=0.760, scale=196, color=0x1E3C5C, alpha=0.16),
    )

    # MORNING DARK
    scenes[("morning", True)] = SceneConfig(
        name="TodayMorning-Dark", period="morning", dark=True, seed=102,
        sky=[(0.0, 0x0B1630), (0.34, 0x1A2A55), (0.64, 0x3E427A), (0.84, 0x8A5E8C), (1.0, 0xE0938F)],
        sun=SunConfig(u=0.755, v=0.262, radius=50, core=0xFFF0D2, glow=0xFF9E86, glow_radius=480,
                      glow_strength=0.62, halo=0xFFC6A8, halo_strength=0.28, halo_radius=220),
        ridges=[
            Ridge(0x4A4E84, 0x9B6E92, 0xE9A0A0, 0.62),
            Ridge(0x3C4175, 0x7D5B88, 0xDB9199, 0.58),
            Ridge(0x2D3364, 0x5C4A7C, 0xC07F92, 0.54),
            Ridge(0x202854, 0x443C6E, 0x9C6B8A, 0.50),
            Ridge(0x161E43, 0x30305D, 0x7A5A82, 0.44),
            Ridge(0x0D1632, 0x1F264C, 0x524A74, 0.38),
        ],
        clouds=[
            Cloud(u=0.30, v=0.305, width=0.52, height=0.030, color=0xF2A6A4, alpha=0.30, seed=6),
            Cloud(u=0.68, v=0.330, width=0.38, height=0.024, color=0xFFB49E, alpha=0.34, seed=8),
        ],
        mists=[
            Mist(after_band=0, v=0.300, thickness=0.018, color=0xD88FA0, alpha=0.22, freq=1.2, phase=0.8),
            Mist(after_band=2, v=0.338, thickness=0.015, color=0xB47A99, alpha=0.18, freq=1.6, phase=2.0),
            Mist(after_band=4, v=0.366, thickness=0.012, color=0x8E6A92, alpha=0.14, freq=2.1, phase=2.8),
        ],
        stars=70, star_color=0xFFF0E4, star_brightness=0.62, star_max_v=0.23, star_seed=21,
        lake=[(0.0, 0xD89A9C), (0.10, 0x7E6E96), (0.36, 0x3E4F7C), (0.72, 0x263A62), (1.0, 0x14274A)],
        reflection=0xFFD9C2, reflection_strength=0.72, shimmer=0xFFE9DD, shimmer_strength=0.45,
        depth_color=0x04101F, depth_scale=0.68,
        bottom_shade=0x04101F, bottom_shade_alpha=0.28,
        left_shade=0x081326, left_shade_alpha=0.16,
        whale=WhaleConfig(u=0.215, waterline_v=0.760, scale=196, color=0x0A1830, alpha=0.30),
    )

    # NOON LIGHT
    scenes[("noon", False)] = SceneConfig(
        name="TodayNoon-Light", period="noon", dark=False, seed=201,
        sky=[(0.0, 0x6FC0EC), (0.40, 0x9CD8F5), (0.74, 0xCBECF7), (1.0, 0xEEF8EE)],
        sun=SunConfig(u=0.765, v=0.158, radius=50, core=0xFFFFFF, glow=0xFFF5BE, glow_radius=500,
                      glow_strength=0.72, halo=0xFFFBE6, halo_strength=0.52, halo_radius=190),
        ridges=[
            Ridge(0x9CC9DF, 0xC9E5EA, 0xF1FAF4, 0.72),
            Ridge(0x84B7D2, 0xB3D8E2, 0xE7F5F1, 0.68),
            Ridge(0x6BA3C4, 0x98C7D9, 0xD6ECEA, 0.62),
            Ridge(0x518BB0, 0x7CB2CB, 0xC1E0E6, 0.56),
            Ridge(0x3A7399, 0x5F9BB9, 0xA3CCDB, 0.50),
            Ridge(0x285C82, 0x4480A2, 0x7FB4CB, 0.42),
        ],
        clouds=[
            Cloud(u=0.24, v=0.135, width=0.40, height=0.036, color=0xFFFFFF, alpha=0.62, seed=12),
            Cloud(u=0.56, v=0.262, width=0.34, height=0.024, color=0xFFFFFF, alpha=0.44, seed=14),
            Cloud(u=0.88, v=0.075, width=0.26, height=0.022, color=0xFFFFFF, alpha=0.34, seed=16),
        ],
        mists=[
            Mist(after_band=0, v=0.292, thickness=0.018, color=0xFFFFFF, alpha=0.36, freq=1.2, phase=0.3),
            Mist(after_band=2, v=0.337, thickness=0.016, color=0xF4FCFF, alpha=0.30, freq=1.6, phase=1.8),
            Mist(after_band=4, v=0.368, thickness=0.012, color=0xFFFFFF, alpha=0.20, freq=2.2, phase=2.5),
        ],
        lake=[(0.0, 0xC9ECEC), (0.14, 0x8CC6DC), (0.44, 0x6FB4D2), (1.0, 0x3D85AC)],
        reflection=0xFFFFFF, reflection_strength=0.85, shimmer=0xFFFFFF, shimmer_strength=0.55,
        depth_color=0x14395C, depth_scale=1.42,
        bottom_shade=0x123A57, bottom_shade_alpha=0.14,
        left_shade=0x164366, left_shade_alpha=0.08,
        whale=WhaleConfig(u=0.215, waterline_v=0.760, scale=196, color=0x18486C, alpha=0.15),
    )

    # NOON DARK
    scenes[("noon", True)] = SceneConfig(
        name="TodayNoon-Dark", period="noon", dark=True, seed=202,
        sky=[(0.0, 0x071C3A), (0.36, 0x0E365F), (0.68, 0x1F6596), (0.88, 0x4E9CC6), (1.0, 0x8FD3E6)],
        sun=SunConfig(u=0.765, v=0.158, radius=50, core=0xF4FDFF, glow=0xB6EEFF, glow_radius=500,
                      glow_strength=0.62, halo=0xE8FBFF, halo_strength=0.36, halo_radius=190),
        ridges=[
            Ridge(0x163F66, 0x3E80A8, 0x7FC2D8, 0.58),
            Ridge(0x123658, 0x32749C, 0x6DB3CD, 0.55),
            Ridge(0x0F2E4E, 0x28658C, 0x5AA1C0, 0.52),
            Ridge(0x0C2643, 0x20567D, 0x478BB0, 0.48),
            Ridge(0x0A1E38, 0x18476C, 0x37779D, 0.44),
            Ridge(0x071731, 0x103A5C, 0x29658B, 0.38),
        ],
        clouds=[
            Cloud(u=0.26, v=0.22, width=0.42, height=0.030, color=0xBFE6F7, alpha=0.26, seed=18),
            Cloud(u=0.60, v=0.285, width=0.34, height=0.022, color=0xA9DCF2, alpha=0.22, seed=20),
        ],
        mists=[
            Mist(after_band=0, v=0.292, thickness=0.018, color=0x9ED8EA, alpha=0.20, freq=1.2, phase=0.5),
            Mist(after_band=2, v=0.337, thickness=0.015, color=0x7AC2DD, alpha=0.17, freq=1.7, phase=1.9),
            Mist(after_band=4, v=0.368, thickness=0.012, color=0x5FAFD0, alpha=0.13, freq=2.2, phase=2.7),
        ],
        stars=22, star_color=0xE8F8FF, star_brightness=0.42, star_max_v=0.20, star_seed=22,
        lake=[(0.0, 0x8FD2E3), (0.10, 0x3680AA), (0.36, 0x1B5B87), (0.70, 0x123F66), (1.0, 0x0B2A4A)],
        reflection=0xE2FAFF, reflection_strength=0.80, shimmer=0xD8F5FF, shimmer_strength=0.55,
        depth_color=0x03101F, depth_scale=0.70,
        bottom_shade=0x04101F, bottom_shade_alpha=0.26,
        left_shade=0x051326, left_shade_alpha=0.16,
        whale=WhaleConfig(u=0.215, waterline_v=0.760, scale=196, color=0x071B33, alpha=0.32),
    )

    # EVENING LIGHT
    scenes[("evening", False)] = SceneConfig(
        name="TodayEvening-Light", period="evening", dark=False, seed=301,
        sky=[(0.0, 0x9EACD6), (0.36, 0xC6B4D8), (0.66, 0xEBB6C0), (0.86, 0xF8B596), (1.0, 0xF79A73)],
        sun=SunConfig(u=0.755, v=0.300, radius=56, core=0xFFF0CE, glow=0xFFA66A, glow_radius=500,
                      glow_strength=0.82, halo=0xFFD2A8, halo_strength=0.44, halo_radius=230),
        ridges=[
            Ridge(0x7B78AA, 0xC290AA, 0xF4B29C, 0.66),
            Ridge(0x6A6A9E, 0xA47E9E, 0xEB9F93, 0.62),
            Ridge(0x585B90, 0x866A94, 0xD98A8A, 0.58),
            Ridge(0x454B80, 0x695784, 0xBC7480, 0.54),
            Ridge(0x323A6A, 0x4E4674, 0x965E75, 0.48),
            Ridge(0x212A54, 0x34335E, 0x6C4A66, 0.42),
        ],
        clouds=[
            Cloud(u=0.28, v=0.205, width=0.46, height=0.032, color=0xF6D3D8, alpha=0.42, seed=30),
            Cloud(u=0.66, v=0.265, width=0.36, height=0.024, color=0xFFC7A8, alpha=0.42, seed=32),
            Cloud(u=0.80, v=0.100, width=0.30, height=0.022, color=0xC9BCE0, alpha=0.34, seed=34),
        ],
        stars=26, star_color=0xFFFFFF, star_brightness=0.35, star_max_v=0.20, star_seed=35,
        mists=[
            Mist(after_band=0, v=0.292, thickness=0.018, color=0xF7C0B2, alpha=0.32, freq=1.2, phase=0.6),
            Mist(after_band=2, v=0.337, thickness=0.015, color=0xEBA9A2, alpha=0.26, freq=1.6, phase=1.8),
            Mist(after_band=4, v=0.368, thickness=0.012, color=0xD3929A, alpha=0.18, freq=2.2, phase=2.6),
        ],
        lake=[(0.0, 0xF2B48E), (0.10, 0xD49C9C), (0.34, 0x8E90B4), (0.68, 0x5C6E96), (1.0, 0x3A4E76)],
        reflection=0xFFD3A0, reflection_strength=0.90, shimmer=0xFFE2C6, shimmer_strength=0.55,
        depth_color=0x1D2A52, depth_scale=1.02,
        bottom_shade=0x162447, bottom_shade_alpha=0.26,
        left_shade=0x1C2348, left_shade_alpha=0.14,
        whale=WhaleConfig(u=0.215, waterline_v=0.760, scale=196, color=0x24335C, alpha=0.22),
    )

    # EVENING DARK
    scenes[("evening", True)] = SceneConfig(
        name="TodayEvening-Dark", period="evening", dark=True, seed=302,
        sky=[(0.0, 0x091226), (0.30, 0x141C44), (0.58, 0x2A2A62), (0.80, 0x5A3C72), (0.93, 0xA85A6E), (1.0, 0xE08A62)],
        sun=SunConfig(u=0.760, v=0.145, radius=44, core=0xFFF6DA, glow=0xBFD4FF, glow_radius=330,
                      glow_strength=0.42, halo=0xDCE9FF, halo_strength=0.26, halo_radius=150,
                      crescent=True, crescent_shift=(-0.36, -0.10), crescent_scale=0.92),
        ridges=[
            Ridge(0x1B2352, 0x4C3C72, 0xC77C7E, 0.52),
            Ridge(0x161D48, 0x3D3466, 0xB06C78, 0.50),
            Ridge(0x12193E, 0x302C5A, 0x985E74, 0.48),
            Ridge(0x0E1536, 0x252652, 0x7C516E, 0.45),
            Ridge(0x0B1230, 0x1B2048, 0x624764, 0.42),
            Ridge(0x070D24, 0x131A3C, 0x443E5C, 0.38),
        ],
        clouds=[
            Cloud(u=0.32, v=0.305, width=0.50, height=0.026, color=0x8B5686, alpha=0.30, seed=36),
            Cloud(u=0.70, v=0.325, width=0.40, height=0.022, color=0xC47A84, alpha=0.34, seed=38),
            Cloud(u=0.48, v=0.190, width=0.32, height=0.020, color=0x6A6AA8, alpha=0.20, seed=40),
        ],
        mists=[
            Mist(after_band=0, v=0.300, thickness=0.017, color=0x9C6C95, alpha=0.20, freq=1.2, phase=0.9),
            Mist(after_band=2, v=0.340, thickness=0.014, color=0x7C5A8E, alpha=0.16, freq=1.6, phase=2.1),
            Mist(after_band=4, v=0.368, thickness=0.011, color=0x5E4C7E, alpha=0.12, freq=2.1, phase=2.9),
        ],
        stars=150, star_color=0xEAF1FF, star_brightness=0.95, star_max_v=0.36, star_seed=37,
        lake=[(0.0, 0xD98A6E), (0.07, 0x6A4A78), (0.28, 0x2E3A6C), (0.62, 0x182B52), (1.0, 0x0A1830)],
        reflection=0xFFD2A0, reflection_strength=0.74, shimmer=0xE6ECFF, shimmer_strength=0.42,
        depth_color=0x020B18, depth_scale=0.72,
        bottom_shade=0x020B18, bottom_shade_alpha=0.32,
        left_shade=0x040B1A, left_shade_alpha=0.18,
        whale=WhaleConfig(u=0.215, waterline_v=0.760, scale=196, color=0x07132A, alpha=0.34),
    )

    return scenes


# --------------------------------------------------------------------------- #
# Output + preview
# --------------------------------------------------------------------------- #

def write_imageset(asset_root: str, period: str, light: Image.Image, dark: Image.Image) -> None:
    asset_name = {"morning": "TodayMorning", "noon": "TodayNoon", "evening": "TodayEvening"}[period]
    folder = os.path.join(asset_root, f"{asset_name}.imageset")
    os.makedirs(folder, exist_ok=True)
    light_name = f"{asset_name}-Light.png"
    dark_name = f"{asset_name}-Dark.png"
    light.save(os.path.join(folder, light_name), optimize=True, compress_level=9)
    dark.save(os.path.join(folder, dark_name), optimize=True, compress_level=9)
    contents = {
        "images": [
            {"filename": light_name, "idiom": "universal"},
            {
                "appearances": [{"appearance": "luminosity", "value": "dark"}],
                "filename": dark_name,
                "idiom": "universal",
            },
        ],
        "info": {"author": "xcode", "version": 1},
    }
    with open(os.path.join(folder, "Contents.json"), "w", encoding="utf-8") as fh:
        json.dump(contents, fh, indent=2, ensure_ascii=False)
        fh.write("\n")


def make_preview(images: dict, path: str) -> None:
    periods = [("morning", "05:00-10:59 morning"), ("noon", "11:00-16:59 noon"), ("evening", "17:00-04:59 evening")]
    thumb_w = 300
    thumb_h = int(round(H * thumb_w / W))
    pad = 18
    label_h = 34
    sheet_w = pad + len(periods) * (thumb_w + pad)
    sheet_h = pad + 2 * (label_h + thumb_h + pad)
    sheet = Image.new("RGB", (sheet_w, sheet_h), (12, 18, 32))
    draw = ImageDraw.Draw(sheet)
    for col, (period, title) in enumerate(periods):
        for row, dark in enumerate([False, True]):
            x = pad + col * (thumb_w + pad)
            y = pad + row * (label_h + thumb_h + pad)
            label = f"{title} - {'dark' if dark else 'light'}"
            draw.text((x + 2, y + 8), label, fill=(226, 236, 250))
            thumb = images[(period, dark)].resize((thumb_w, thumb_h), Image.Resampling.LANCZOS)
            sheet.paste(thumb, (x, y + label_h))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sheet.save(path, optimize=True, compress_level=9)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", default=None, help="flat output directory (inspection mode)")
    parser.add_argument("--asset-root", default="GameMate/Assets.xcassets")
    parser.add_argument("--preview", default="DesignSnapshots/today-periods/preview.png")
    parser.add_argument("--only", choices=["morning", "noon", "evening"], default=None)
    parser.add_argument("--scheme", choices=["light", "dark"], default=None)
    args = parser.parse_args()

    scenes = build_scenes()
    rendered = {}
    for (period, dark), cfg in scenes.items():
        if args.only and period != args.only:
            continue
        if args.scheme and ("dark" if dark else "light") != args.scheme:
            continue
        image = render(cfg)
        rendered[(period, dark)] = image
        if args.out:
            os.makedirs(args.out, exist_ok=True)
            path = os.path.join(args.out, cfg.name + ".png")
            image.save(path, optimize=True, compress_level=9)
            print(f"wrote {path} ({os.path.getsize(path):,} bytes)")

    if args.out is None:
        for period in ["morning", "noon", "evening"]:
            light = rendered.get((period, False))
            dark = rendered.get((period, True))
            if light is None or dark is None:
                continue
            write_imageset(args.asset_root, period, light, dark)
            asset_name = {"morning": "TodayMorning", "noon": "TodayNoon", "evening": "TodayEvening"}[period]
            for suffix in ("Light", "Dark"):
                p = os.path.join(args.asset_root, f"{asset_name}.imageset", f"{asset_name}-{suffix}.png")
                print(f"wrote {p} ({os.path.getsize(p):,} bytes)")
        if len(rendered) == 6:
            make_preview(rendered, args.preview)
            print(f"wrote {args.preview} ({os.path.getsize(args.preview):,} bytes)")


if __name__ == "__main__":
    main()
