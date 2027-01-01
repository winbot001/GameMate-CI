import CryptoKit
import XCTest
@testable import GameMate

/// 证书指纹 Pinning：恒定时间比对、主机不匹配拒绝、DER 哈希匹配放行、篡改字节拒绝。
///
/// 判定入口是纯函数 `verifyCertificateDER(_:host:expectedHost:expectedSHA256:)`，
/// 所以这里不需要真的跑一次 TLS 握手，也能把每一条拒绝路径钉死。
final class PinnedHTTPSessionTests: XCTestCase {

    /// 一段假的「证书 DER」：我们只验证哈希口径与比较逻辑，不验证 X.509 结构
    private let der = Data("gamemate-self-signed-leaf-certificate".utf8)
    private let host = "203.0.113.10"

    private var fingerprint: String { PinnedHTTPSessionDelegate.sha256Hex(of: der) }

    // MARK: - SHA-256 口径

    func testSHA256MatchesKnownVector() {
        // SHA-256("abc") 的标准测试向量
        XCTAssertEqual(
            PinnedHTTPSessionDelegate.sha256Hex(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testSHA256OfEmptyData() {
        XCTAssertEqual(
            PinnedHTTPSessionDelegate.sha256Hex(of: Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
    }

    func testSHA256OutputIsLowercaseHex64() {
        let value = fingerprint
        XCTAssertEqual(value.count, 64)
        XCTAssertEqual(value, value.lowercased())
        XCTAssertTrue(value.allSatisfy { $0.isHexDigit })
    }

    func testSHA256IsStableForSameBytes() {
        XCTAssertEqual(PinnedHTTPSessionDelegate.sha256Hex(of: der), fingerprint)
        XCTAssertEqual(
            PinnedHTTPSessionDelegate.sha256Hex(of: Data(der)),
            fingerprint
        )
    }

    func testSHA256DiffersForDifferentBytes() {
        var tampered = der
        tampered.append(0x00)
        XCTAssertNotEqual(PinnedHTTPSessionDelegate.sha256Hex(of: tampered), fingerprint)
    }

    // MARK: - 恒定时间比较

    func testConstantTimeEqualsAcceptsIdenticalStrings() {
        XCTAssertTrue(PinnedHTTPSessionDelegate.constantTimeEquals(fingerprint, fingerprint))
    }

    func testConstantTimeEqualsRejectsSameLengthDifference() {
        var other = Array(fingerprint)
        other[0] = other[0] == "a" ? "b" : "a"
        XCTAssertFalse(PinnedHTTPSessionDelegate.constantTimeEquals(fingerprint, String(other)))
    }

    func testConstantTimeEqualsRejectsDifferenceAtLastCharacter() {
        var other = Array(fingerprint)
        other[other.count - 1] = other[other.count - 1] == "f" ? "e" : "f"
        XCTAssertFalse(PinnedHTTPSessionDelegate.constantTimeEquals(fingerprint, String(other)))
    }

    func testConstantTimeEqualsRejectsDifferentLengths() {
        XCTAssertFalse(PinnedHTTPSessionDelegate.constantTimeEquals(fingerprint, String(fingerprint.dropLast())))
        XCTAssertFalse(PinnedHTTPSessionDelegate.constantTimeEquals(fingerprint, fingerprint + "0"))
    }

    func testConstantTimeEqualsHandlesEmptyStrings() {
        XCTAssertTrue(PinnedHTTPSessionDelegate.constantTimeEquals("", ""))
        XCTAssertFalse(PinnedHTTPSessionDelegate.constantTimeEquals("", "a"))
    }

    func testConstantTimeEqualsIsCaseSensitive() {
        XCTAssertFalse(PinnedHTTPSessionDelegate.constantTimeEquals(fingerprint.uppercased(), fingerprint))
    }

    // MARK: - 放行

    func testVerifyPassesWithMatchingHostAndFingerprint() {
        XCTAssertTrue(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: host,
                expectedHost: host,
                expectedSHA256: fingerprint
            )
        )
    }

    func testVerifyPassesWithUppercaseFingerprint() {
        XCTAssertTrue(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: host,
                expectedHost: host,
                expectedSHA256: fingerprint.uppercased()
            )
        )
    }

    func testVerifyPassesWithColonSeparatedFingerprint() {
        let colon = stride(from: 0, to: 64, by: 2).map { offset -> String in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: offset)
            let end = fingerprint.index(start, offsetBy: 2)
            return String(fingerprint[start..<end])
        }.joined(separator: ":").uppercased()
        XCTAssertTrue(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: host,
                expectedHost: host,
                expectedSHA256: colon
            )
        )
    }

    func testVerifyIsHostCaseInsensitive() {
        XCTAssertTrue(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: "Example.COM",
                expectedHost: "example.com",
                expectedSHA256: fingerprint
            )
        )
    }

    func testVerifyStripsIPv6Brackets() {
        XCTAssertTrue(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: "[::1]",
                expectedHost: "::1",
                expectedSHA256: fingerprint
            )
        )
    }

    // MARK: - 拒绝

    func testVerifyRejectsHostMismatch() {
        XCTAssertFalse(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: "198.51.100.7",
                expectedHost: host,
                expectedSHA256: fingerprint
            )
        )
    }

    func testVerifyRejectsEmptyConfiguredHost() {
        XCTAssertFalse(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: host,
                expectedHost: "   ",
                expectedSHA256: fingerprint
            )
        )
    }

    func testVerifyRejectsTamperedDerBytes() {
        var tampered = der
        tampered[0] = tampered[0] &+ 1
        XCTAssertFalse(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                tampered,
                host: host,
                expectedHost: host,
                expectedSHA256: fingerprint
            )
        )
    }

    func testVerifyRejectsEmptyDer() {
        XCTAssertFalse(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                Data(),
                host: host,
                expectedHost: host,
                expectedSHA256: fingerprint
            )
        )
    }

    func testVerifyRejectsMalformedFingerprint() {
        XCTAssertFalse(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: host,
                expectedHost: host,
                expectedSHA256: "not-a-real-fingerprint"
            )
        )
    }

    func testVerifyRejectsWrongButWellFormedFingerprint() {
        XCTAssertFalse(
            PinnedHTTPSessionDelegate.verifyCertificateDER(
                der,
                host: host,
                expectedHost: host,
                expectedSHA256: String(repeating: "0", count: 64)
            )
        )
    }

    // MARK: - 代理对象

    func testDelegateNormalizesConfiguredValues() {
        let delegate = PinnedHTTPSessionDelegate(
            expectedHost: "[::1]",
            expectedSHA256: fingerprint.uppercased()
        )
        XCTAssertEqual(delegate.expectedHost, "::1")
        XCTAssertEqual(delegate.expectedSHA256, fingerprint)
    }

    func testDelegateStartsWithoutRejection() {
        let delegate = PinnedHTTPSessionDelegate(expectedHost: host, expectedSHA256: fingerprint)
        XCTAssertFalse(delegate.hasRejectedCertificate)
        XCTAssertNil(delegate.rejectedHost)
        XCTAssertFalse(delegate.takeRejection())
    }

    func testDelegateTakeRejectionIsIdempotent() {
        let delegate = PinnedHTTPSessionDelegate(expectedHost: host, expectedSHA256: fingerprint)
        XCTAssertFalse(delegate.takeRejection())
        XCTAssertFalse(delegate.takeRejection())
    }

    func testNormalizedHostHandlesBracketsAndWhitespace() {
        XCTAssertEqual(PinnedHTTPSessionDelegate.normalizedHost("  [2001:DB8::1] "), "2001:db8::1")
        XCTAssertEqual(PinnedHTTPSessionDelegate.normalizedHost("Example.COM"), "example.com")
        XCTAssertEqual(PinnedHTTPSessionDelegate.normalizedHost(""), "")
    }

    func testDelegateIsUsableAsURLSessionDelegate() {
        // 只验证「能挂到 URLSession 上」这条类型关系成立（真握手需要真证书，不在单测里做）
        let delegate = PinnedHTTPSessionDelegate(expectedHost: host, expectedSHA256: fingerprint)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        XCTAssertFalse(delegate.takeRejection())
        XCTAssertEqual(delegate.expectedHost, host)
    }
}