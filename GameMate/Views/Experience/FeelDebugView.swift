import Foundation
import SwiftUI
import UIKit

/// 三指长按「我们」标题才出现的隐藏手感调试页入口。
struct ThreeFingerLongPress: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        let recognizer = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.fire(_:))
        )
        recognizer.numberOfTouchesRequired = 3
        recognizer.minimumPressDuration = 0.8
        recognizer.cancelsTouchesInView = false
        view.addGestureRecognizer(recognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    final class Coordinator: NSObject {
        private let action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
        }

        @objc func fire(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began else { return }
            action()
        }
    }
}

/// 轻量手感调试页：现场调弹簧与触觉，只影响本机。
struct FeelDebugView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage(GMotionDebug.quickResponseKey)
    private var quickResponse = GMotionDebug.defaultQuickResponse
    @AppStorage(GMotionDebug.quickDampingKey)
    private var quickDamping = GMotionDebug.defaultQuickDamping
    @AppStorage(GMotionDebug.standardResponseKey)
    private var standardResponse = GMotionDebug.defaultStandardResponse
    @AppStorage(GMotionDebug.standardDampingKey)
    private var standardDamping = GMotionDebug.defaultStandardDamping
    @AppStorage(GMotionDebug.hapticIntensityKey)
    private var hapticIntensity = GMotionDebug.defaultHapticIntensity

    var body: some View {
        NavigationStack {
            Form {
                Section("quick 弹簧") {
                    slider("response", value: $quickResponse, range: 0.15...0.6)
                    slider("damping", value: $quickDamping, range: 0.6...1.0)
                }

                Section("standard 弹簧") {
                    slider("response", value: $standardResponse, range: 0.2...0.7)
                    slider("damping", value: $standardDamping, range: 0.6...1.0)
                }

                Section("触觉") {
                    slider("强度", value: $hapticIntensity, range: 0...1)
                }

                Section {
                    Button("恢复默认") {
                        reset()
                        GMHaptic.selection()
                    }
                } footer: {
                    Text("三指长按「我们」标题进入；只影响本机，不上传。")
                }
            }
            .navigationTitle("手感调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func slider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer(minLength: 0)
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.gmNumeric(13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
            }
            Slider(value: value, in: range)
        }
    }

    private func reset() {
        quickResponse = GMotionDebug.defaultQuickResponse
        quickDamping = GMotionDebug.defaultQuickDamping
        standardResponse = GMotionDebug.defaultStandardResponse
        standardDamping = GMotionDebug.defaultStandardDamping
        hapticIntensity = GMotionDebug.defaultHapticIntensity
        GMotionDebug.reset()
    }
}