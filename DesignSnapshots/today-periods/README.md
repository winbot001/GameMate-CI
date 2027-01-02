# 今天页多时段背景素材 · TodayMorning / TodayNoon / TodayEvening

「今天」页（`MistHomeView` → `MistBackdrop(style: .front, period: todayPeriod)`）按设备本地时间切换的整屏背景图，对应 `TodayPeriod` 的三个时段。由 `tools/render_today_backdrops.py` 程序化渲染（Python + numpy + Pillow），可重复生成。

- **拼图预览**：`DesignSnapshots/today-periods/preview.png`（上排浅色、下排深色；列从左到右为清晨 / 白天 / 傍晚·夜晚）
- **素材位置**：`GameMate/Assets.xcassets/TodayMorning.imageset` / `TodayNoon.imageset` / `TodayEvening.imageset`，每个 imageset 含 Any（浅色）与 Dark（深色）两张，`Contents.json` 用 `appearances: [luminosity/dark]` 区分。
- **规格**：1206 × 2622 px（@3x，iPhone 16 Pro 同款；与 `MistBackdropRenderer` 的 1000 × 2000 舞台 1:2 比例一致），RGB PNG，单张均 < 1.5 MB。

## 文件清单

| 时段 | 时间（本地） | imageset | 浅色（Any） | 深色（Dark） | 画面 |
| --- | --- | --- | --- | --- | --- |
| 清晨 | 05:00–10:59 | `TodayMorning` | `TodayMorning-Light.png`（1,287,665 B） | `TodayMorning-Dark.png`（1,292,792 B） | 淡青→暖杏晨光，低角度柔和日光浮在山脊后；深色版为拂晓靛蓝 + 玫瑰色地平线、少量晨星 |
| 白天 | 11:00–16:59 | `TodayNoon` | `TodayNoon-Light.png`（1,311,603 B） | `TodayNoon-Dark.png`（1,311,451 B） | 明亮清透的晴空与高位太阳、清透湖面；深色版为深海蓝 + 高位明月 |
| 傍晚·夜晚 | 17:00–次日 04:59 | `TodayEvening` | `TodayEvening-Light.png`（1,293,897 B） | `TodayEvening-Dark.png`（1,280,416 B） | 柔紫→暖橙暮色，落日贴近山脊；深色版为星夜 + 弯月 + 暖橙余晖 |

## 构图约定（延续雾光 Mist 风格）

- 右侧太阳 / 月亮（清晨约 76% 宽、24% 高处，白天更高，傍晚贴近山脊），带柔和光晕与湖面反光柱；
- 中部六层远山 + 山间薄雾 + 湖面；中上部叠加名句局部渐暗遮罩（y ≈ 9%–62.5%），保证白色名句可读；
- 湖面左下隐约的鲸尾剪影与水波纹（约 21.5% 宽、76% 高处，低对比度，被玻璃卡片覆盖后几乎只作纹理）；
- 顶部保留页头「今天」与日期的空间；底部渐暗，给玻璃材质信息卡、黑胶组件与底栏收底；无尖锐噪点，天空/湖面带 1 LSB 抖动防色带。

## 重新生成 / 自检

```sh
python tools/render_today_backdrops.py            # 重新写入 Assets.xcassets 与 preview.png（约 1 分钟）
python tools/render_today_backdrops.py --out /tmp/bg   # 只输出 6 张平铺 PNG 供对比
python tools/check_today_backdrops.py             # 校验 6 张 PNG 的签名/尺寸/体积、Contents.json 与 Swift 接线
```

依赖：Python 3.10+、`numpy`、`Pillow`（仅生成脚本需要，App 运行时不依赖）。

## 加载路径

`MistBackdrop.resolvedImage(dark:)` → `TodayPeriodAsset.image(for: period, dark: dark)` → `UIImage(named: period.assetName, in: .main, compatibleWith: traits)`。命中即用整图；只有缺图时才回退到 `MistBackdropRenderer` + `TodayBackdropTone` 的程序化降级配色。`TodayPeriodTests` 里的 `testBackdropAssetsLoadForEveryPeriodAndScheme` 与 `testBackdropAssetFoldersAndContentsAreWellFormed` 在 iOS 模拟器上验证素材确实编入并可命中。
