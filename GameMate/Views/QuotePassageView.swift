import SwiftUI

/// 醍醐灌顶：默认是文库里的名人名句（带作者/出处）；切到古文时附生僻字注音与白话译文。
struct QuotePassageView: View {
    let passage: DailyPassage
    var footprintTint: Color? = nil

    @State private var translation: String?
    @State private var translating = false
    @State private var failed = false
    @State private var speaker = SpeechSpeaker()

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.xs) {
                Text("「")
                    .font(.gmSerif(34))
                    .foregroundStyle(Theme.accent.opacity(0.28))
                    .offset(y: 3)

                Text(passage.text)
                    .font(.gmSerif(17))
                    .lineSpacing(7)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if !passage.isFamousQuote {
                let notes = PinyinAnnotator.annotation(for: passage.text, limit: 10)
                if !notes.isEmpty {
                    Text("注音　\(notes)")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                translationBlock
            }

            HStack(spacing: Space.s) {
                Text(passage.source)
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)

                Spacer(minLength: 0)

                Button {
                    if speaker.isPreparing {
                        speaker.stop()
                    } else if speaker.isPaused {
                        speaker.resume()
                    } else if speaker.isSpeaking {
                        speaker.pause()
                    } else {
                        speaker.speak(passage.text)
                    }
                } label: {
                    HStack(spacing: 4) {
                        if speaker.isPreparing {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(Theme.accent)
                        } else {
                            Image(systemName: speaker.isPaused ? "play.fill"
                                  : (speaker.isSpeaking ? "pause.fill" : "speaker.wave.2.fill"))
                        }
                        Text(speaker.isPreparing ? "准备中"
                             : (speaker.isPaused ? "继续" : (speaker.isSpeaking ? "暂停" : "朗读")))
                    }
                    .font(.gmCompactControl)
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Theme.accentSoft))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(speaker.isPreparing ? "取消准备"
                                     : (speaker.isPaused ? "继续朗读"
                                        : (speaker.isSpeaking ? "暂停朗读" : "朗读这段摘抄")))

                Text(passage.isFamousQuote ? "名句" : "经典")
                    .font(.gmCompactControl)
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.accentAlt.opacity(0.12)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(tint: Theme.deepBlue, footprintTint: footprintTint)
        .task(id: passage.text) {
            translation = passage.isFamousQuote ? nil : QuoteTranslation.cached(passage.text)
            failed = false
        }
        .onChange(of: passage.text) { _, _ in
            speaker.stop()
        }
        .onDisappear {
            speaker.stop()
        }
    }

    @ViewBuilder
    private var translationBlock: some View {
        if translating {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在译成白话…")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.top, 2)
        } else if let translation {
            HStack(alignment: .top, spacing: 6) {
                Text("白话")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.accentText)
                    .padding(.top, 2)

                Text(translation)
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.top, 2)
        } else if failed {
            Button("重试白话译文") {
                Task { await loadTranslation() }
            }
            .font(.gmCompactControl)
            .foregroundStyle(Theme.accentText)
        } else if QuoteTranslation.hasKey {
            Button("看白话译文") {
                Task { await loadTranslation() }
            }
            .font(.gmCompactControl)
            .foregroundStyle(Theme.accentText)
        } else {
            Text("配置 \(AIChatConfig.current.provider.title) Key 后可看白话译文")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    private func loadTranslation() async {
        guard !translating else { return }
        translating = true
        failed = false
        do {
            translation = try await QuoteTranslation.translate(passage.text)
        } catch {
            failed = true
        }
        translating = false
    }
}
