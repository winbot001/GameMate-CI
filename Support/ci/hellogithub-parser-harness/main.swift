import Foundation

// Windows / 无 Xcode 环境下的纯逻辑 harness：
// swiftc GameMate/Core/HTMLText.swift GameMate/Models/HelloGitHubModels.swift \
//        GameMate/Services/HelloGitHubParser.swift Support/ci/hellogithub-parser-harness/main.swift -o hg-harness
// ./hg-harness GameMateTests/Fixtures/HelloGitHub128.sample.md

var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        failures += 1
        print("FAIL: \(message)")
    }
}

func loadFixture() -> String {
    let args = CommandLine.arguments
    let path = args.count > 1 ? args[1] : "GameMateTests/Fixtures/HelloGitHub128.sample.md"
    return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
}

let fixture = loadFixture()
check(!fixture.isEmpty, "fixture loaded from disk")
let volume = HelloGitHubParser.parse(fixture, volume: 128)

check(volume.volume == 128, "volume number")
check(volume.title == "《HelloGitHub》第 128 期", "title: \(volume.title)")
check(volume.categories.map(\.name) == ["C 项目", "C# 项目", "C++ 项目", "Go 项目", "Skills", "Swift 项目", "其它"], "categories: \(volume.categoryNames)")
check(volume.projectCount == 13, "project count: \(volume.projectCount)")
check(volume.sourceURL?.absoluteString == "https://hellogithub.com/periodical/volume/128", "source url")

if let first = volume.categories.first?.projects.first {
    check(first.number == 1, "first number")
    check(first.name == "astroterm", "first name")
    check(first.category == "C 项目", "first category")
    check(first.repoFullName == "da-luce/astroterm", "first repo")
    check(first.url?.absoluteString == "https://github.com/da-luce/astroterm", "target decoded: \(first.url?.absoluteString ?? "nil")")
    check(first.summary.hasPrefix("终端里的天文馆。"), "first summary")
    check(!first.summary.contains("<img") && !first.summary.contains("<p"), "no html in summary")
    check(first.imageURL?.absoluteString == "https://raw.githubusercontent.com/521xueweihan/img5/main/hellogithub/128/654385890.png", "image url")
} else {
    check(false, "first project parsed")
}

if let disc = volume.projects.first(where: { $0.name == "DiscImageStudio" }) {
    check(disc.category == "C# 项目", "disc category")
    check(disc.url?.absoluteString == "https://github.com/JiaFeiMiao-K-Cat/DiscImageStudio", "disc url")
    check(!disc.summary.contains("@卡诺") && !disc.summary.contains("来自") && !disc.summary.contains("分享"), "credit stripped: \(disc.summary.suffix(20))")
} else {
    check(false, "DiscImageStudio parsed")
}
check(volume.projects.first(where: { $0.name == "Claude-Code-Game-Studios" })?.category == "Skills", "Skills category")
check(volume.projects.first(where: { $0.name == "esp32-iphone-agent" })?.category == "Swift 项目", "Swift category")
check(volume.projects.first(where: { $0.name == "swarm-cursors" })?.category == "其它", "其它 category")
check(!volume.projects.contains { $0.name.localizedCaseInsensitiveContains("ucloud") || $0.name.contains("OpenIM") }, "sponsors excluded")
check(!volume.projects.contains { $0.summary.contains("『上一期』") || $0.summary.contains("推荐开源项目") }, "footer excluded")

// links
check(HelloGitHubParser.resolveURL("https://hellogithub.com/periodical/statistics/click?target=https%3A%2F%2Fgithub.com%2Fowner%2Frepo")?.absoluteString == "https://github.com/owner/repo", "encoded target")
check(HelloGitHubParser.resolveURL("https://github.com/apple/swift")?.absoluteString == "https://github.com/apple/swift", "direct github link")
check(HelloGitHubParser.resolveURL("//github.com/acme/one")?.absoluteString == "https://github.com/acme/one", "protocol relative")
check(HelloGitHubParser.resolveURL("github.com/acme/three")?.absoluteString == "https://github.com/acme/three", "bare domain")
check(HelloGitHubParser.resolveURL("acme/two")?.absoluteString == "https://github.com/acme/two", "bare owner/repo")
check(HelloGitHubParser.resolveURL("/owner/repo", base: URL(string: "https://hellogithub.com/periodical/volume/128"))?.absoluteString == "https://hellogithub.com/owner/repo", "relative with base")
check(HelloGitHubParser.resolveURL("/owner/repo")?.absoluteString == "https://github.com/owner/repo", "relative without base")
check(HelloGitHubParser.resolveURL("javascript:alert(1)") == nil, "reject javascript")
check(HelloGitHubParser.repoFullName(from: URL(string: "https://github.com/sponsors/foo")) == nil, "reject reserved owner")

// malformed
check(HelloGitHubParser.parse("", volume: 128).projects.isEmpty, "empty input")
check(HelloGitHubParser.parse("plain text", volume: 3).projects.isEmpty, "plain text")
check(HelloGitHubParser.parse("### 只有分类\n没有标题", volume: 5).projects.isEmpty, "category only")
let variant = """
# 《HelloGitHub》第 101 期
## 内容
### Rust 项目
1、[ok](https://github.com/acme/ok): 半角冒号也认。
2、这不是一条项目，只是普通正文
3、[English](https://github.com/acme/en): Colon with 中文 desc.
```
# 不是标题
1、[fake](https://github.com/fake/fake)：代码块不算
```
"""
let variantVolume = HelloGitHubParser.parse(variant, volume: 101)
check(variantVolume.projects.map(\.name) == ["ok", "English"], "variant names: \(variantVolume.projects.map(\.name))")
check(variantVolume.projects.first?.summary == "半角冒号也认。", "variant summary: \(variantVolume.projects.first?.summary ?? "")")

// search
check(volume.matching(query: "wireshark").map(\.name) == ["wireshark"], "query name")
check(volume.matching(category: "Go 项目").map(\.name) == ["ArcMD"], "category filter")
check(volume.matching(category: "go 项目").map(\.name) == ["ArcMD"], "category case-insensitive")
check(volume.matching(category: "Skills").count == 2, "Skills count")
check(volume.matching(query: "astroterm 终端").map(\.name) == ["astroterm"], "multi-term query")
check(volume.matching(query: "不存在的关键词xyz").isEmpty, "no match")
check(volume.matching(limit: 3).count == 3, "limit")
check(volume.diverseSelection(limit: 7).count == 7 && Set(volume.diverseSelection(limit: 7).map(\.category)).count == 7, "diverse selection")
check(HelloGitHubParser.parseLatestVolume(fromREADME: "| [第 128 期](/content/HelloGitHub128.md) | [第 9 期](/content/HelloGitHub9.md) |") == 128, "latest from README")
check(HelloGitHubParser.parseVolumeNumber(fromReleaseURL: URL(string: "https://github.com/521xueweihan/HelloGitHub/releases/tag/vol.128")!) == 128, "release url volume")
check(HelloGitHubParser.cleanSummary("一款工具。来自 [@卡诺](https://hellogithub.com/user/abc) 的分享") == "一款工具。", "cleanSummary credit")

if failures == 0 {
    print("HelloGitHub harness: ALL PASSED (\(volume.projectCount) projects, \(volume.categories.count) categories)")
    exit(0)
} else {
    print("HelloGitHub harness: \(failures) FAILED")
    exit(1)
}
