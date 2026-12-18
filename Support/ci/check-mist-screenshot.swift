import Foundation
import CoreGraphics
import ImageIO

// 截图渲染校验：不仅看方差，还看内容区域亮度/非白覆盖/暗部覆盖，拦住白屏+状态栏或半渲染画面。
// 用法：check-mist-screenshot <png 路径>
// 输出 OK ... 并 exit 0；否则输出 FAIL ... 并 exit 1。
let args = CommandLine.arguments
guard args.count >= 2 else {
    print("FAIL usage: check-mist-screenshot <png>")
    exit(2)
}
let path = args[1]
let name = URL(fileURLWithPath: path).lastPathComponent

guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    print("FAIL unreadable \(name)")
    exit(1)
}
let w = img.width
let h = img.height
guard w == 1206, h == 2622 else {
    print("FAIL size \(w)x\(h) \(name)")
    exit(1)
}

let tw = 80
let th = 174
guard let ctx = CGContext(
    data: nil,
    width: tw,
    height: th,
    bitsPerComponent: 8,
    bytesPerRow: tw * 4,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    print("FAIL ctx \(name)")
    exit(1)
}
ctx.interpolationQuality = .high
ctx.draw(img, in: CGRect(x: 0, y: 0, width: tw, height: th))
guard let data = ctx.data else {
    print("FAIL data \(name)")
    exit(1)
}
let px = data.assumingMemoryBound(to: UInt8.self)

// 只统计内容区域（去掉顶部状态栏/灵动岛和底部 home indicator 区域）。
let y0 = Int(Double(th) * 0.10)
let y1 = Int(Double(th) * 0.90)
var values: [Double] = []
var nonWhite = 0
var dark = 0
var count = 0
for y in y0..<y1 {
    for x in 0..<tw {
        let o = (y * tw + x) * 4
        let r = Double(px[o])
        let g = Double(px[o + 1])
        let b = Double(px[o + 2])
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        values.append(lum)
        count += 1
        if r < 245 || g < 245 || b < 245 { nonWhite += 1 }
        if lum < 180 { dark += 1 }
    }
}
guard count > 0 else {
    print("FAIL empty content \(name)")
    exit(1)
}
let mean = values.reduce(0, +) / Double(count)
let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(count)
let std = sqrt(variance)
let far = values.filter { abs($0 - mean) > 12 }.count
let nonWhiteFrac = Double(nonWhite) / Double(count)
let darkFrac = Double(dark) / Double(count)
let farFrac = Double(far) / Double(count)

// 黑胶页在浅色模式下也使用深色舞台；其余按文件名前缀判断浅/深页面。
let isDeck = name.contains("-deck")
let isLight = name.hasPrefix("light-") && !isDeck

var reasons: [String] = []
if std < 10 { reasons.append("std=\(String(format: "%.1f", std))<10") }
if farFrac < 0.12 { reasons.append("far=\(String(format: "%.0f%%", farFrac * 100))<12%") }
if isLight {
    if mean < 80 || mean > 248 { reasons.append("mean=\(String(format: "%.1f", mean)) out of 80...248") }
    if nonWhiteFrac < 0.55 { reasons.append("nonWhite=\(String(format: "%.0f%%", nonWhiteFrac * 100))<55%") }
    if farFrac < 0.15 { reasons.append("far=\(String(format: "%.0f%%", farFrac * 100))<15%") }
} else {
    if mean > 120 { reasons.append("darkPageMean=\(String(format: "%.1f", mean))>120") }
    if nonWhiteFrac < 0.90 { reasons.append("nonWhite=\(String(format: "%.0f%%", nonWhiteFrac * 100))<90%") }
    if darkFrac < 0.80 { reasons.append("dark=\(String(format: "%.0f%%", darkFrac * 100))<80%") }
    if std < 12 { reasons.append("std=\(String(format: "%.1f", std))<12") }
    if farFrac < 0.15 { reasons.append("far=\(String(format: "%.0f%%", farFrac * 100))<15%") }
}

if !reasons.isEmpty {
    print(String(
        format: "FAIL %@ mean=%.1f std=%.1f nonWhite=%.0f%% dark=%.0f%% far=%.0f%% :: %@",
        name, mean, std, nonWhiteFrac * 100, darkFrac * 100, farFrac * 100, reasons.joined(separator: ", ")
    ))
    exit(1)
}
print(String(
    format: "OK %dx%d mean=%.1f std=%.1f nonWhite=%.0f%% dark=%.0f%% far=%.0f%% %@",
    w, h, mean, std, nonWhiteFrac * 100, darkFrac * 100, farFrac * 100, name
))
