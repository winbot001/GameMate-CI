import SwiftUI
import SafariServices

extension URL {
    var isReadableWebLink: Bool {
        guard let scheme = scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return host?.isEmpty == false
    }
}

struct SafariView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if url.isReadableWebLink {
            WebReader(url: url)
        } else {
            ContentUnavailableView {
                Label("链接无法打开", systemImage: "link")
            } description: {
                Text("仅支持 HTTP 和 HTTPS 网页。")
            } actions: {
                Button("返回") { dismiss() }
            }
        }
    }
}

private struct WebReader: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.barCollapsingEnabled = true
        let controller = SFSafariViewController(url: url, configuration: configuration)
        controller.preferredControlTintColor = UIColor(Theme.accentAlt)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// sheet(item:) 需要一个 Identifiable 的包裹
struct ReadingLink: Identifiable {
    let id: String
    let url: URL

    init(_ url: URL) {
        self.url = url
        self.id = url.absoluteString
    }
}
