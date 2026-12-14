import SwiftUI
import UIKit
import Observation

enum ChatTheme: String, CaseIterable, Identifiable {
    case system
    case auto
    case mist
    case sage
    case sand
    case sea
    case lavender
    case slate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "默认"
        case .auto: return "跟随系统"
        case .mist: return "雾蓝"
        case .sage: return "豆绿"
        case .sand: return "暖沙"
        case .sea: return "海盐"
        case .lavender: return "薰衣草"
        case .slate: return "石板"
        }
    }

    /// 默认那档交给 AppBackground，其余是随深浅色切换的两色渐变。
    /// 注意：这些是**用户自选的内容背景**，不是主题 chrome，因此保留各自的色相；
    /// 应用本身的强调色请一律走 `Theme` / `Tundra`。
    var colors: [Color]? {
        switch self {
        case .system:
            return nil
        case .auto:
            return [Theme.bg, Theme.surface2]
        case .mist:
            return Self.pair(
                light: (0.86, 0.91, 0.97), (0.96, 0.97, 0.99),
                dark: (0.05, 0.10, 0.15), (0.07, 0.14, 0.20)
            )
        case .sage:
            return Self.pair(
                light: (0.86, 0.93, 0.88), (0.95, 0.97, 0.94),
                dark: (0.06, 0.12, 0.09), (0.09, 0.18, 0.13)
            )
        case .sand:
            return Self.pair(
                light: (0.95, 0.90, 0.82), (0.99, 0.96, 0.91),
                dark: (0.13, 0.10, 0.07), (0.18, 0.15, 0.10)
            )
        case .sea:
            return Self.pair(
                light: (0.85, 0.94, 0.95), (0.95, 0.98, 0.98),
                dark: (0.04, 0.12, 0.15), (0.07, 0.18, 0.22)
            )
        case .lavender:
            return Self.pair(
                light: (0.91, 0.89, 0.96), (0.97, 0.96, 0.99),
                dark: (0.09, 0.08, 0.14), (0.14, 0.12, 0.21)
            )
        case .slate:
            return Self.pair(
                light: (0.87, 0.90, 0.93), (0.96, 0.97, 0.98),
                dark: (0.06, 0.09, 0.12), (0.09, 0.14, 0.19)
            )
        }
    }

    private static func pair(
        light: (Double, Double, Double), _ lightEnd: (Double, Double, Double),
        dark: (Double, Double, Double), _ darkEnd: (Double, Double, Double)
    ) -> [Color] {
        let start = Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: value.0, green: value.1, blue: value.2, alpha: 1)
        })
        let end = Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? darkEnd : lightEnd
            return UIColor(red: value.0, green: value.1, blue: value.2, alpha: 1)
        })
        return [start, end]
    }
}

/// 用户自己选的聊天背景图。做成可观察对象，选完立刻在助手页生效，
/// 不用等页面重建。
@MainActor
@Observable
final class ChatBackground {
    static let shared = ChatBackground()

    private(set) var image: UIImage?

    private init() {
        image = Self.loadFromDisk()
    }

    func save(_ newImage: UIImage) {
        guard let data = newImage.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: Self.fileURL, options: .atomic)
        image = newImage
    }

    func remove() {
        try? FileManager.default.removeItem(at: Self.fileURL)
        image = nil
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("chat_background.jpg")
    }

    private static func loadFromDisk() -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return UIImage(data: data)
    }
}

/// 聊天页背景：优先用户选的图片，其次是主题渐变
struct ChatBackgroundView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        if let image = ChatBackground.shared.image {
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                Theme.photoScrim
                    .ignoresSafeArea()
            }
        } else if let colors = settings.chatTheme.colors {
            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        } else {
            AppBackground()
        }
    }
}

/// 一排可选的主题色块，设置页和聊天页的背景面板共用
struct ChatThemeSwatches: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.m) {
                ForEach(ChatTheme.allCases) { theme in
                    Button {
                        settings.chatTheme = theme
                        settings.save()
                        ChatBackground.shared.remove()
                    } label: {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: theme.colors ?? [Theme.cardHigh, Theme.card],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(width: 54, height: 54)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(
                                            settings.chatTheme == theme && ChatBackground.shared.image == nil
                                                ? Theme.accent
                                                : Theme.stroke,
                                            lineWidth: settings.chatTheme == theme ? 2 : 1
                                        )
                                )
                            Text(theme.title)
                                .font(.gmMeta)
                                .foregroundStyle(
                                    settings.chatTheme == theme ? Theme.accentText : Theme.secondaryText
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }
}