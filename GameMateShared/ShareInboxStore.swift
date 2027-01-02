import Foundation

/// 分享载荷的共享收件箱。
///
/// 免费自签 / 无 App Group 的环境里 `containerURL(forSecurityApplicationGroupIdentifier:)`
/// 会返回 nil——这里的每一个写入方法都必须**安静地失败**（返回 false / nil），
/// 让分享扩展转去 `gamemate://share` 链接兜底，绝不崩、不白屏。
///
/// 目录结构（相对共享容器）：
/// - `share_inbox/<payload-id>.json`：载荷本身
/// - `share_inbox/images/<uuid>.jpg`：分享进来的图片原件
struct ShareInboxStore {
    /// 与主 App / Widget / 分享扩展三处保持一致
    static let appGroupID = "group.com.example.gamemate"
    static let directoryName = "share_inbox"
    static let imagesDirectoryName = "images"

    /// nil = 这台设备上拿不到共享容器（未签名 / 未配置 App Group）
    let containerURL: URL?

    init(containerURL: URL?) {
        self.containerURL = containerURL
    }

    /// 生产用：读系统共享容器；拿不到就是 nil，由调用方走链接兜底
    static func appGroup() -> ShareInboxStore {
        ShareInboxStore(
            containerURL: FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: appGroupID
            )
        )
    }

    /// 有没有可用的共享目录。false 时调用方**必须**换成链接兜底
    var isAvailable: Bool { containerURL != nil }

    // MARK: - 载荷

    /// 写入一条载荷；返回是否真的落盘成功
    @discardableResult
    func save(_ payload: SharePayload) -> Bool {
        guard let base = containerURL, inboxDirectory(in: base) != nil else { return false }
        do {
            let data = try JSONEncoder().encode(payload)
            try data.write(to: fileURL(for: payload.id, in: base), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func load(id: UUID) -> SharePayload? {
        guard let base = containerURL else { return nil }
        let url = fileURL(for: id, in: base)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SharePayload.self, from: data)
    }

    /// 最近一条还没消费的分享（主 App 冷启动时兜底用）
    func latest() -> SharePayload? {
        guard let base = containerURL, let directory = inboxDirectory(in: base) else { return nil }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return nil
        }
        let payloads: [SharePayload] = names
            .filter { $0.hasSuffix(".json") }
            .compactMap { name in
                guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else {
                    return nil
                }
                return try? JSONDecoder().decode(SharePayload.self, from: data)
            }
        return payloads.max { $0.createdAt < $1.createdAt }
    }

    /// 读出来并删掉：一条分享只消费一次，绝不重复弹同一条。
    /// 载荷里的图片原件也一起删，避免共享目录里越攒越多孤儿图。
    func consume(id: UUID) -> SharePayload? {
        let payload = load(id: id)
        remove(id: id)
        if let path = payload?.imageRelativePath {
            removeImage(relativePath: path)
        }
        return payload
    }

    func remove(id: UUID) {
        guard let base = containerURL else { return }
        try? FileManager.default.removeItem(at: fileURL(for: id, in: base))
    }

    /// 清掉所有超过 `age` 的残留（扩展被杀在半路时不会永久留垃圾），
    /// 再顺手扫一遍「没有任何 JSON 引用」的图片。
    func prune(olderThan age: TimeInterval = 24 * 60 * 60, now: Date = Date()) {
        guard let base = containerURL, let directory = inboxDirectory(in: base) else { return }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return
        }
        for name in names where name.hasSuffix(".json") {
            let url = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let payload = try? JSONDecoder().decode(SharePayload.self, from: data) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            if now.timeIntervalSince(payload.createdAt) > age {
                remove(id: payload.id)
                if let path = payload.imageRelativePath {
                    removeImage(relativePath: path)
                }
            }
        }

        removeUnreferencedImages(in: directory)
    }

    /// 删除某张图片：`resolvedImageURL` 已经做过路径逃逸校验。
    private func removeImage(relativePath: String) {
        guard let url = resolvedImageURL(for: relativePath) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// 共享目录里不再被任何剩余 JSON 引用的图片统一清掉。
    private func removeUnreferencedImages(in directory: URL) {
        let imagesDirectory = directory.appendingPathComponent(Self.imagesDirectoryName, isDirectory: true)
        guard let imageNames = try? FileManager.default.contentsOfDirectory(atPath: imagesDirectory.path) else {
            return
        }

        var referenced = Set<String>()
        if let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
            for name in names where name.hasSuffix(".json") {
                let url = directory.appendingPathComponent(name)
                guard let data = try? Data(contentsOf: url),
                      let payload = try? JSONDecoder().decode(SharePayload.self, from: data),
                      let path = payload.imageRelativePath else { continue }
                referenced.insert(path)
            }
        }

        for name in imageNames {
            let relative = Self.imagesDirectoryName + "/" + name
            guard !referenced.contains(relative) else { continue }
            try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(name))
        }
    }

    // MARK: - 图片

    /// 图片写进共享目录，返回相对路径；没有容器就返回 nil（调用方只能丢弃图片）
    func saveImage(_ data: Data) -> String? {
        guard let base = containerURL, !data.isEmpty else { return nil }
        guard let directory = inboxDirectory(in: base) else { return nil }
        let images = directory.appendingPathComponent(Self.imagesDirectoryName, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)) != nil else {
            return nil
        }
        let relativePath = Self.imagesDirectoryName + "/" + UUID().uuidString + ".jpg"
        do {
            try data.write(to: images.appendingPathComponent((relativePath as NSString).lastPathComponent), options: .atomic)
            return relativePath
        } catch {
            return nil
        }
    }

    func imageData(for relativePath: String) -> Data? {
        guard let url = resolvedImageURL(for: relativePath) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// 路径逃逸校验：`../` / 绝对路径一律拒绝
    func resolvedImageURL(for relativePath: String) -> URL? {
        guard let base = containerURL, let directory = inboxDirectory(in: base) else { return nil }
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { return nil }
        let candidate = directory.appendingPathComponent(trimmed).standardizedFileURL
        let root = directory.standardizedFileURL
        guard candidate.path == root.path || candidate.path.hasPrefix(root.path + "/") else { return nil }
        return candidate
    }

    // MARK: - 内部

    private func inboxDirectory(in base: URL) -> URL? {
        let directory = base.appendingPathComponent(Self.directoryName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        } catch {
            // 目录建不出来（只读容器 / 容器被系统回收）：按不可用处理
            return nil
        }
    }

    private func fileURL(for id: UUID, in base: URL) -> URL {
        base
            .appendingPathComponent(Self.directoryName, isDirectory: true)
            .appendingPathComponent("\(id.uuidString).json")
    }
}