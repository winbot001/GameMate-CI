import CryptoKit
import Foundation
import Security

/// 严格证书指纹 Pinning 的 `URLSession` 代理。
///
/// 只做一件事：服务端信任评估时，把叶子证书的 DER 字节算成 SHA-256，
/// 与配对时拿到的指纹做**恒定时间**比对，并核对手里的 host 与配置的 host 一致。
/// 任何一项不满足就 `.cancelAuthenticationChallenge`——**绝不**降级成「先放过去」，
/// 也绝不依赖 `Info.plist` 的全局放宽 ATS。
///
/// 这个类不持有时钟、不持有网络，核心判定是一个纯函数
/// `verifyCertificateDER(_:host:expectedHost:expectedSHA256:)`，可以 100% 单测覆盖。
final class PinnedHTTPSessionDelegate: NSObject, URLSessionDelegate {
    /// 配对时配置的 host（已小写）
    let expectedHost: String
    /// 配对时配置的 64 位小写 hex 指纹
    let expectedSHA256: String

    private let rejectionLock = NSLock()
    private var rejectionCount = 0
    private var lastRejectedHost: String?

    init(expectedHost: String, expectedSHA256: String) {
        self.expectedHost = Self.normalizedHost(expectedHost)
        self.expectedSHA256 = CloudPairingParser.normalizeFingerprint(expectedSHA256)
            ?? expectedSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        super.init()
    }

    // MARK: - 判定结果记账
    //
    // URLSession 在 `.cancelAuthenticationChallenge` 之后给上层的是一个笼统的错误，
    // 所以这里把「刚刚确实因为指纹/host 不对而拒绝」记下来，
    // `CloudBridgeClient` 据此把错误翻成一句「证书对不上」的人话，而不是「网络失败」。

    var hasRejectedCertificate: Bool {
        rejectionLock.lock()
        defer { rejectionLock.unlock() }
        return rejectionCount > 0
    }

    var rejectedHost: String? {
        rejectionLock.lock()
        defer { rejectionLock.unlock() }
        return lastRejectedHost
    }

    func takeRejection() -> Bool {
        rejectionLock.lock()
        defer { rejectionLock.unlock() }
        let had = rejectionCount > 0
        rejectionCount = 0
        lastRejectedHost = nil
        return had
    }

    func resetRejection() {
        rejectionLock.lock()
        defer { rejectionLock.unlock() }
        rejectionCount = 0
        lastRejectedHost = nil
    }

    private func recordRejection(host: String) {
        rejectionLock.lock()
        defer { rejectionLock.unlock() }
        rejectionCount += 1
        lastRejectedHost = host
    }

    // MARK: - URLSessionDelegate

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            // 客户端证书之类的挑战交给系统默认处理；我们只负责服务端信任
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let host = challenge.protectionSpace.host
        guard let trust = challenge.protectionSpace.serverTrust,
              let der = Self.leafCertificateDER(from: trust) else {
            recordRejection(host: host)
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        guard Self.verifyCertificateDER(
            der,
            host: host,
            expectedHost: expectedHost,
            expectedSHA256: expectedSHA256
        ) else {
            recordRejection(host: host)
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        // 自签证书链的锚点就是它自己；这里显式用 `.useCredential` 交回系统验过的 trust
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    // MARK: - 纯逻辑（单测主战场）

    /// 核心判定：host 一致 + DER 的 SHA-256 与配置指纹一致。
    ///
    /// * 任何一项为空 / 长度不对 → `false`
    /// * host 比较大小写不敏感（`protectionSpace.host` 在 IPv6 下也可能带方括号）
    /// * 指纹比较走恒定时间，避免计时侧信道
    static func verifyCertificateDER(
        _ der: Data,
        host: String,
        expectedHost: String,
        expectedSHA256: String
    ) -> Bool {
        guard !der.isEmpty else { return false }

        let actualHost = normalizedHost(host)
        let configuredHost = normalizedHost(expectedHost)
        guard !actualHost.isEmpty, !configuredHost.isEmpty else { return false }
        guard constantTimeEquals(actualHost, configuredHost) else { return false }

        guard let expected = CloudPairingParser.normalizeFingerprint(expectedSHA256) else { return false }
        let actual = sha256Hex(of: der)
        guard actual.count == expected.count else { return false }
        return constantTimeEquals(actual, expected)
    }

    /// 对 DER 字节求 SHA-256，输出 64 位小写 hex（与 `openssl x509 -fingerprint -sha256` 同口径）
    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 恒定时间字符串比较。
    ///
    /// 长度不等时仍然走完整循环（用 `0` 补位），不会因为「前几位就不一样」提前返回，
    /// 这样攻击者没法通过响应时间逐位猜指纹。
    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference: UInt8 = left.count == right.count ? 0 : 1
        let count = max(left.count, right.count)
        for index in 0..<count {
            let a: UInt8 = index < left.count ? left[index] : 0
            let b: UInt8 = index < right.count ? right[index] : 0
            difference |= a ^ b
        }
        return difference == 0
    }

    /// host 归一化：去空白、去 IPv6 方括号、小写。
    static func normalizedHost(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }

    /// 取证书链里的**叶子证书** DER 字节（`SecTrustCopyCertificateChain` 的第一个元素）。
    static func leafCertificateDER(from trust: SecTrust) -> Data? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return nil
        }
        return SecCertificateCopyData(leaf) as Data
    }
}