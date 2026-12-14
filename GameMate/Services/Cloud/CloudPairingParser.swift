import Foundation

/// 一次成功解析出来的配对信息。
///
/// 这是「从剪贴板到 Keychain」中间唯一的结构：解析器只负责校验与归一化，
/// 不碰存储、不碰网络，所以可以 100% 用纯逻辑单测覆盖。
struct CloudPairing: Equatable, Hashable {
    /// 协议版本，目前只有 `1`
    var version: Int
    /// 公网 IP 或域名（已小写、已去掉 IPv6 方括号）
    var host: String
    var port: Int
    /// Bearer Token（长度 ≥ `CloudPairingParser.minimumTokenLength`）
    var token: String
    /// 归一化后的 64 位小写 hex 证书指纹
    var certificateSHA256: String

    init(
        version: Int = CloudPairingParser.pairingVersion,
        host: String,
        port: Int,
        token: String,
        certificateSHA256: String
    ) {
        self.version = version
        self.host = CloudPairingParser.normalizeHost(host) ?? host
        self.port = port
        self.token = token
        self.certificateSHA256 = CloudPairingParser.normalizeFingerprint(certificateSHA256) ?? certificateSHA256
    }

    /// `1.2.3.4:8443`
    var endpointText: String { "\(host):\(port)" }

    /// 拼回一条可复制的配对串（设置页展示 / 单测 round-trip 用）
    var pairingLink: String { CloudPairingParser.pairingLink(for: self) }
}

/// 配对串解析失败的具体原因。每一种都对应一句能说给用户听的话。
enum CloudPairingError: String, Error, Equatable, CaseIterable {
    /// 根本不是配对链接（空串、别的 scheme）
    case notAPairingLink
    /// host 缺失或含非法字符
    case invalidHost
    /// port 不在 1...65535
    case invalidPort
    /// token 少于 16 个字符
    case tokenTooShort
    /// sha256 不是标准 64 位 hex（即使去掉冒号/空格也不行）
    case invalidFingerprint
    /// 协议版本不是 1
    case unsupportedVersion

    /// 给用户看的一句话（不出现工程话，也不回显 token / 指纹原文）
    var userMessage: String {
        switch self {
        case .notAPairingLink:
            return "这段文字不是云端配置串，复制完整的一行再试。"
        case .invalidHost:
            return "配置串里的服务器地址不对，重新复制一次完整配置串。"
        case .invalidPort:
            return "配置串里的端口不对，重新复制一次完整配置串。"
        case .tokenTooShort:
            return "配置串里的凭据不完整，可能是复制时被截断了。"
        case .invalidFingerprint:
            return "配置串里的证书指纹不完整，可能是复制时被截断了。"
        case .unsupportedVersion:
            return "这条配置串来自更新的版本，先把 App 更新一下。"
        }
    }
}

/// 解析结果。用显式枚举而不是 `Result`，是为了能直接 `XCTAssertEqual`。
enum CloudPairingParseResult: Equatable {
    case success(CloudPairing)
    case failure(CloudPairingError)

    var pairing: CloudPairing? {
        if case .success(let value) = self { return value }
        return nil
    }

    var error: CloudPairingError? {
        if case .failure(let value) = self { return value }
        return nil
    }

    var isSuccess: Bool { pairing != nil }
}

/// `gamemate-cloud://pair?v=1&host=...&port=...&token=...&sha256=...` 的解析器。
///
/// 刻意做成纯函数集合：不读剪贴板、不写文件、不发请求，
/// 这样「缺字段 / 非法端口 / 冒号指纹 / 大小写 / URL 编码」都能一条条单测钉死。
enum CloudPairingParser {
    /// 首选 scheme（与 `Support/Info.plist` 注册的一致）
    static let scheme = "gamemate-cloud"
    /// 兼容既有 `gamemate://` 路由：`gamemate://cloud-pair?...`
    static let alternateScheme = "gamemate"
    static let alternateHost = "cloud-pair"
    static let alternatePathSuffix = "/cloud-pair"

    static let pairingVersion = 1
    /// token 最短长度：64 位 hex 之外也允许用户自己造的短凭据，但不接受明显残缺的
    static let minimumTokenLength = 16
    /// 标准 SHA-256 指纹长度
    static let fingerprintLength = 64
    static let maximumHostLength = 253

    private static let hexCharacters = CharacterSet(charactersIn: "0123456789abcdef")
    private static let hostCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:"
    )
    /// 指纹里允许出现的分隔符。这里用 `Set<Character>` 而不是 `CharacterSet`：
    /// `String.filter` 交出来的是 `Character`，而 `CharacterSet.contains` 只吃 `Unicode.Scalar`。
    private static let fingerprintSeparators = Set(":-_ .")

    // MARK: - 入口

    /// 解析一条配对串（也接受前后带空白的整段文字）。
    static func parse(_ raw: String) -> CloudPairingParseResult {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = URL(string: text), let rawScheme = url.scheme?.lowercased() else {
            return .failure(.notAPairingLink)
        }
        guard rawScheme == scheme || rawScheme == alternateScheme else {
            return .failure(.notAPairingLink)
        }
        guard matchesExpectedShape(url: url, scheme: rawScheme) else {
            return .failure(.notAPairingLink)
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(.notAPairingLink)
        }
        return parse(components: components)
    }

    /// 直接喂 `URLComponents`（`AppRouter` 的深链入口走这条，省一次 `URL` 往返）。
    static func parse(components: URLComponents) -> CloudPairingParseResult {
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name.lowercased() == name }?.value
        }

        let rawVersion = value("v")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let version: Int
        if rawVersion.isEmpty {
            version = pairingVersion
        } else if let parsed = Int(rawVersion) {
            version = parsed
        } else {
            return .failure(.unsupportedVersion)
        }
        guard version == pairingVersion else { return .failure(.unsupportedVersion) }

        guard let host = normalizeHost(value("host") ?? "") else {
            return .failure(.invalidHost)
        }

        guard let rawPort = value("port")?.trimmingCharacters(in: .whitespacesAndNewlines),
              let port = Int(rawPort),
              (1...65535).contains(port) else {
            return .failure(.invalidPort)
        }

        let token = (value("token") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count >= minimumTokenLength else { return .failure(.tokenTooShort) }

        guard let fingerprint = normalizeFingerprint(value("sha256") ?? "") else {
            return .failure(.invalidFingerprint)
        }

        return .success(
            CloudPairing(
                version: version,
                host: host,
                port: port,
                token: token,
                certificateSHA256: fingerprint
            )
        )
    }

    // MARK: - 归一化

    /// host 归一化：去空白、去 IPv6 方括号、校验字符集、统一小写。
    /// 非法则返回 nil（调用方据此报「地址不对」）。
    static func normalizeHost(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        guard !value.isEmpty, value.count <= maximumHostLength else { return nil }
        guard value.unicodeScalars.allSatisfy({ hostCharacters.contains($0) }) else { return nil }

        if value.contains(":") {
            // IPv6：至少两段，且只能是 hex 与冒号
            guard value.filter({ $0 == ":" }).count >= 2 else { return nil }
            let squeezed = value.replacingOccurrences(of: "::", with: ":")
            guard squeezed.split(separator: ":").allSatisfy({ part in
                !part.isEmpty && part.count <= 4
                    && part.unicodeScalars.allSatisfy { hexCharacters.contains($0) }
            }) else {
                return nil
            }
            return value.lowercased()
        }

        guard !value.hasPrefix("."), !value.hasSuffix("."), !value.contains("..") else { return nil }
        return value.lowercased()
    }

    /// 指纹归一化：兼容 `AA:BB:...`、大小写混杂、空格/连字符分隔、`0x` 前缀，
    /// 最终一律压成 64 位小写 hex；任何不满足长度的都返回 nil。
    static func normalizeFingerprint(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("0x") { value.removeFirst(2) }
        value = String(value.filter { !fingerprintSeparators.contains($0) })
        guard value.count == fingerprintLength else { return nil }
        guard value.unicodeScalars.allSatisfy({ hexCharacters.contains($0) }) else { return nil }
        return value
    }

    // MARK: - 生成 / 提取

    /// 把配对信息拼回一条可复制的配置串。
    static func pairingLink(for pairing: CloudPairing) -> String {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "v", value: String(pairing.version)),
            URLQueryItem(name: "host", value: pairing.host),
            URLQueryItem(name: "port", value: String(pairing.port)),
            URLQueryItem(name: "token", value: pairing.token),
            URLQueryItem(name: "sha256", value: pairing.certificateSHA256)
        ]
        return components.string ?? "\(scheme)://pair?v=\(pairing.version)&host=\(pairing.host)&port=\(pairing.port)"
    }

    /// 从一段任意文字（典型场景：剪贴板里粘了说明 + 链接）里抠出第一条**能解析成功**的配对串。
    /// 抠不出来就返回 nil，调用方给一句「这段文字不是配置串」。
    static func extractPairingLink(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if parse(trimmed).isSuccess { return trimmed }

        for marker in ["gamemate-cloud://", "gamemate://cloud-pair", "GAMEMATE-CLOUD://"] {
            var searchRange = trimmed.startIndex..<trimmed.endIndex
            while let found = trimmed.range(of: marker, options: [.caseInsensitive], range: searchRange) {
                let tail = trimmed[found.lowerBound...]
                let end = tail.firstIndex(where: { $0.isWhitespace || $0.isNewline }) ?? tail.endIndex
                let candidate = String(tail[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if parse(candidate).isSuccess { return candidate }
                searchRange = found.upperBound..<trimmed.endIndex
            }
        }
        return nil
    }

    // MARK: - 内部

    /// scheme 对了还不够：还要长得像配对链接，避免把别的深链误当配对。
    private static func matchesExpectedShape(url: URL, scheme: String) -> Bool {
        let host = url.host?.lowercased() ?? ""
        if scheme == alternateScheme {
            let path = url.path.lowercased()
            return host == alternateHost || path.hasSuffix(alternatePathSuffix)
        }
        // gamemate-cloud://pair?…
        return host.isEmpty || host == "pair"
    }
}