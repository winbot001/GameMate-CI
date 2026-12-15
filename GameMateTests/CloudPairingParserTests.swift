import XCTest
@testable import GameMate

/// 配对串解析：标准串 / 冒号指纹 / 大小写 / 缺字段 / 非法端口 / 非法指纹长度 / URL 编码。
///
/// 这一层是纯函数，没有任何 I/O，所以每个分支都必须钉死——
/// 配对串一旦解析错了，后面存进去的凭据就是错的，用户只会看到「连不上」。
final class CloudPairingParserTests: XCTestCase {

    private let host = "203.0.113.10"
    private let token = "a1b2c3d4e5f60718293a4b5c6d7e8f90" + "00112233445566778899aabbccddeeff"
    private let fingerprint = "4ef7e8a45721b609c7b4a04991e16ed333488e3ddec4772308fa5332e149690d"

    // MARK: - 脚手架

    private func link(
        scheme: String = "gamemate-cloud",
        authority: String = "pair",
        version: String? = "1",
        host: String? = nil,
        port: String? = "8443",
        token: String? = nil,
        sha256: String? = nil,
        extra: [String] = []
    ) -> String {
        var parts: [String] = []
        if let version { parts.append("v=" + version) }
        if let value = host ?? self.host.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            parts.append("host=" + value)
        }
        if let port { parts.append("port=" + port) }
        if let value = token ?? self.token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            parts.append("token=" + value)
        }
        // 指纹默认用夹具里那条；`sha256` 只有测试非法格式时才会显式传
        parts.append("sha256=" + (sha256 ?? fingerprint))
        parts.append(contentsOf: extra)
        return scheme + "://" + authority + "?" + parts.joined(separator: "&")
    }

    private func parseSuccess(_ raw: String, file: StaticString = #filePath, line: UInt = #line) -> CloudPairing? {
        let result = CloudPairingParser.parse(raw)
        switch result {
        case .success(let pairing):
            return pairing
        case .failure(let error):
            XCTFail("本该解析成功，实际失败：\(error.rawValue)", file: file, line: line)
            return nil
        }
    }

    private func assertFailure(
        _ raw: String,
        _ expected: CloudPairingError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(CloudPairingParser.parse(raw), .failure(expected), file: file, line: line)
    }

    // MARK: - 正常路径

    func testStandardPairingLinkParses() {
        guard let pairing = parseSuccess(link()) else { return }
        XCTAssertEqual(pairing.version, 1)
        XCTAssertEqual(pairing.host, host)
        XCTAssertEqual(pairing.port, 8443)
        XCTAssertEqual(pairing.token, token)
        XCTAssertEqual(pairing.certificateSHA256, fingerprint)
        XCTAssertEqual(pairing.endpointText, "\(host):8443")
    }

    func testPairingLinkWithSurroundingWhitespaceParses() {
        let padded = "\n  " + link() + "  \n"
        XCTAssertNotNil(parseSuccess(padded))
    }

    func testColonSeparatedFingerprintIsNormalized() {
        let colon = fingerprint.uppercased()
            .enumerated()
            .compactMap { index, character -> String? in
                if index > 0, index % 2 == 0 { return ":" + String(character) }
                return String(character)
            }
            .joined()
        XCTAssertEqual(colon.count, 95, "32 组冒号分隔应当是 95 个字符")
        guard let pairing = parseSuccess(link(sha256: colon.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed))) else {
            return
        }
        XCTAssertEqual(pairing.certificateSHA256, fingerprint)
    }

    func testUppercaseFingerprintIsLowercased() {
        guard let pairing = parseSuccess(link(sha256: fingerprint.uppercased())) else { return }
        XCTAssertEqual(pairing.certificateSHA256, fingerprint)
    }

    func testFingerprintWithSpacesAndDashesIsNormalized() {
        let spaced = String(fingerprint.prefix(32)) + " - " + String(fingerprint.suffix(32))
        guard let pairing = parseSuccess(link(sha256: spaced.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed))) else {
            return
        }
        XCTAssertEqual(pairing.certificateSHA256, fingerprint)
    }

    func testTokenWithPercentEncodingIsDecoded() {
        let encoded = "abcdefghijklmnop" + "%2Btail"
        guard let pairing = parseSuccess(link(token: encoded)) else { return }
        XCTAssertEqual(pairing.token, "abcdefghijklmnop+tail")
    }

    func testHostWithPercentEncodingIsDecoded() {
        guard let pairing = parseSuccess(link(host: "Example.COM")) else { return }
        XCTAssertEqual(pairing.host, "example.com")
    }

    func testMinimumLengthTokenIsAccepted() {
        let short = String(repeating: "a", count: CloudPairingParser.minimumTokenLength)
        guard let pairing = parseSuccess(link(token: short)) else { return }
        XCTAssertEqual(pairing.token, short)
    }

    func testMissingVersionDefaultsToOne() {
        guard let pairing = parseSuccess(link(version: nil)) else { return }
        XCTAssertEqual(pairing.version, CloudPairingParser.pairingVersion)
    }

    func testAlternateSchemeWithCloudPairHostParses() {
        let raw = link(scheme: "gamemate", authority: "cloud-pair")
        XCTAssertNotNil(parseSuccess(raw))
    }

    func testAlternateSchemeWithCloudPairPathParses() {
        let raw = "gamemate://open/cloud-pair?v=1&host=\(host)&port=8443&token=\(token)&sha256=\(fingerprint)"
        XCTAssertNotNil(parseSuccess(raw))
    }

    // MARK: - 非法 host / port

    func testMissingHostIsRejected() {
        let raw = "gamemate-cloud://pair?v=1&port=8443&token=\(token)&sha256=\(fingerprint)"
        assertFailure(raw, .invalidHost)
    }

    func testEmptyHostIsRejected() {
        assertFailure(link(host: ""), .invalidHost)
    }

    func testHostWithIllegalCharactersIsRejected() {
        // 空格经 URL 编码后仍是空格，归一化时必须被拒
        assertFailure(link(host: "evil%20host"), .invalidHost)
    }

    func testPortZeroIsRejected() {
        assertFailure(link(port: "0"), .invalidPort)
    }

    func testPortAboveRangeIsRejected() {
        assertFailure(link(port: "65536"), .invalidPort)
    }

    func testNonNumericPortIsRejected() {
        assertFailure(link(port: "https"), .invalidPort)
    }

    func testMissingPortIsRejected() {
        assertFailure(link(port: nil), .invalidPort)
    }

    func testBoundaryPortsAreAccepted() {
        XCTAssertNotNil(parseSuccess(link(port: "1")))
        XCTAssertNotNil(parseSuccess(link(port: "65535")))
    }

    // MARK: - 非法 token / 指纹 / 版本

    func testShortTokenIsRejected() {
        assertFailure(link(token: "abc"), .tokenTooShort)
    }

    func testMissingTokenIsRejected() {
        let raw = "gamemate-cloud://pair?v=1&host=\(host)&port=8443&sha256=\(fingerprint)"
        assertFailure(raw, .tokenTooShort)
    }

    func testShortFingerprintIsRejected() {
        assertFailure(link(sha256: String(fingerprint.prefix(63))), .invalidFingerprint)
    }

    func testLongFingerprintIsRejected() {
        assertFailure(link(sha256: fingerprint + "00"), .invalidFingerprint)
    }

    func testNonHexFingerprintIsRejected() {
        let bogus = String(repeating: "z", count: 64)
        assertFailure(link(sha256: bogus), .invalidFingerprint)
    }

    func testMissingFingerprintIsRejected() {
        let raw = "gamemate-cloud://pair?v=1&host=\(host)&port=8443&token=\(token)"
        assertFailure(raw, .invalidFingerprint)
    }

    func testUnsupportedVersionIsRejected() {
        assertFailure(link(version: "2"), .unsupportedVersion)
    }

    func testNonNumericVersionIsRejected() {
        assertFailure(link(version: "one"), .unsupportedVersion)
    }

    // MARK: - 根本不是配对链接

    func testEmptyStringIsNotAPairingLink() {
        assertFailure("", .notAPairingLink)
    }

    func testOtherSchemeIsNotAPairingLink() {
        assertFailure("https://example.com/pair?v=1", .notAPairingLink)
    }

    func testPlainWordIsNotAPairingLink() {
        assertFailure("随便一句话", .notAPairingLink)
    }

    func testAlternateSchemeWithWrongHostIsNotAPairingLink() {
        assertFailure(link(scheme: "gamemate", authority: "today"), .notAPairingLink)
    }

    func testPrimarySchemeWithWrongAuthorityIsNotAPairingLink() {
        assertFailure(link(authority: "today"), .notAPairingLink)
    }

    // MARK: - 生成与提取

    func testPairingLinkRoundTrip() {
        guard let pairing = parseSuccess(link()) else { return }
        let rebuilt = CloudPairingParser.pairingLink(for: pairing)
        XCTAssertNotNil(parseSuccess(rebuilt))
        XCTAssertEqual(CloudPairingParser.parse(rebuilt), .success(pairing))
    }

    func testExtractPairingLinkFromChattyText() {
        let text = "在腾讯云上跑完脚本，复制这一行：\n  \(link())  \n然后粘进设置页"
        XCTAssertEqual(CloudPairingParser.extractPairingLink(from: text), link())
    }

    func testExtractPairingLinkReturnsNilForUnrelatedText() {
        XCTAssertNil(CloudPairingParser.extractPairingLink(from: "今天天气不错"))
    }

    func testExtractPairingLinkSkipsBrokenCandidates() {
        let broken = "gamemate-cloud://pair?v=1&host=&port=0&token=x&sha256=y"
        let text = broken + " " + link()
        XCTAssertEqual(CloudPairingParser.extractPairingLink(from: text), link())
    }

    // MARK: - 归一化细节

    func testNormalizeHostLowercasesAndStripsBrackets() {
        XCTAssertEqual(CloudPairingParser.normalizeHost("[::1]"), "::1")
        XCTAssertEqual(CloudPairingParser.normalizeHost("Example.COM "), "example.com")
    }

    func testNormalizeHostRejectsEmptyAndSpaces() {
        XCTAssertNil(CloudPairingParser.normalizeHost(""))
        XCTAssertNil(CloudPairingParser.normalizeHost("a b"))
        XCTAssertNil(CloudPairingParser.normalizeHost("..bad"))
    }

    func testNormalizeFingerprintHandlesHexPrefix() {
        XCTAssertEqual(CloudPairingParser.normalizeFingerprint("0x" + fingerprint), fingerprint)
    }

    func testNormalizeFingerprintRejectsEmpty() {
        XCTAssertNil(CloudPairingParser.normalizeFingerprint(""))
        XCTAssertNil(CloudPairingParser.normalizeFingerprint(":::"))
    }

    func testParseResultAccessors() {
        let result = CloudPairingParser.parse(link())
        XCTAssertTrue(result.isSuccess)
        XCTAssertNotNil(result.pairing)
        XCTAssertNil(result.error)

        let failure = CloudPairingParser.parse("nope")
        XCTAssertFalse(failure.isSuccess)
        XCTAssertNil(failure.pairing)
        XCTAssertEqual(failure.error, .notAPairingLink)
    }

    func testEveryPairingErrorHasUserMessage() {
        for error in CloudPairingError.allCases {
            XCTAssertFalse(error.userMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    func testPairingInitNormalizesFields() {
        let pairing = CloudPairing(
            host: "[::1]",
            port: 8443,
            token: token,
            certificateSHA256: fingerprint.uppercased()
        )
        XCTAssertEqual(pairing.host, "::1")
        XCTAssertEqual(pairing.certificateSHA256, fingerprint)
    }
}