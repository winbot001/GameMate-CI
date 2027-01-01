import UIKit
import SwiftUI

/// 分享扩展的入口控制器。
///
/// iOS 会在 `com.apple.share-services` 的 principal class 上实例化这个控制器并呈现它的 view。
/// 流程：读 `extensionContext` 里的 item provider → 渲染苔原绿弹窗 → 用户点动作 →
/// `UIApplication.open` 拉起主 App（`gamemate://share…`）→ 关闭扩展自己。
///
/// 任何一步失败都走「安静降级」：读不到内容就显示一句实话，绝不 crash、绝不白屏。
final class ShareViewController: UIViewController {
    private let model = ShareExtensionModel()
    private var didLoadContent = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        embedSwiftUI()
        loadContent()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 系统有时在 viewDidLoad 之后才把 extensionContext 塞进来，这里补一次
        if !didLoadContent {
            loadContent()
        }
    }

    // MARK: - 装配

    private func embedSwiftUI() {
        let root = ShareExtensionView(
            model: model,
            onAction: { [weak self] action in
                self?.handle(action)
            },
            onCancel: { [weak self] in
                self?.cancelExtension()
            }
        )

        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)

        // 弹窗高度：内容不到半屏，别把整块屏幕铺满
        preferredContentSize = CGSize(width: 0, height: 430)
    }

    private func loadContent() {
        guard !didLoadContent else { return }
        guard let context = extensionContext else { return }
        didLoadContent = true

        let providers = (context.inputItems as? [NSExtensionItem])?
            .flatMap { $0.attachments ?? [] } ?? []

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.load(providers: providers)
        }
    }

    // MARK: - 动作

    private func handle(_ action: ShareAction) {
        guard let link = model.submit(action) else { return }
        open(link)
    }

    /// 拉起主 App。
    ///
    /// 扩展进程里 `UIApplication.shared.open` 不可用，标准做法是沿 responder 链
    /// 找能响应 `openURL:` 的对象（分享扩展的宿主在链上）；链上没有就退回
    /// `extensionContext.open`。两条都失败也只是留在原地，不会崩。
    private func open(_ url: URL) {
        // 先给 SwiftUI 一帧把「已提交」状态画出来，再关扩展
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            if self.openViaResponderChain(url) {
                self.completeRequest()
                return
            }
            self.extensionContext?.open(url) { [weak self] _ in
                self?.completeRequest()
            }
        }
    }

    private func openViaResponderChain(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector) {
                current.perform(selector, with: url)
                return true
            }
            responder = current.next
        }
        return false
    }

    private func cancelExtension() {
        extensionContext?.cancelRequest(withError: ShareExtensionError.cancelled)
    }

    private func completeRequest() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}

/// 取消时给系统一个明确的错误，`NSExtensionCancellationError` 是约定俗成的域
enum ShareExtensionError: Error {
    case cancelled
}

extension ShareExtensionError: LocalizedError {
    var errorDescription: String? { "用户取消了分享" }
}