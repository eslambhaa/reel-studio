import AppKit
import ReelStudioCore
import SwiftUI

/// Optional. Without a key the app never mentions suggestions anywhere else.
struct CaptionKeyCard: View {
  private let secrets = SecretStore()
  @State private var key = ""
  @State private var hasKey = false
  @State private var failure: String?

  var body: some View {
    Card("اقتراح الكابشن", .edit) {
      Text(
        hasKey
          ? "شغال. هتلاقي زرار «اقترح كابشن» في صفحة كل ريل، و«اسأل عن أرقامك» في التحليلات، واقتراح الأفكار. مكتوب عند كل واحد إيه اللي بيتبعت لجوجل. الكابشن بيبعت العنوان والمكتوب وكلمة الرد، والفيديو لأ. في الخطة المجانية، جوجل ممكن يستخدم الكلام ده في تحسين خدماته."
          : "اختياري. بمفتاح مجاني من Google AI Studio، التطبيق يقترح كابشن من عنوان الريل."
      )
      .font(.plex(13)).foregroundStyle(.token(.muted))
      if let failure { WarningRow(text: failure, isBad: true) }
      if hasKey {
        Button("امسح المفتاح") { change { try secrets.remove(.ai) } }.buttonStyle(QuietButton())
      } else {
        SecretField(title: "المفتاح", text: $key)
        HStack(spacing: 12) {
          Button("احفظ المفتاح") {
            change {
              try secrets.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: .ai)
              key = ""
            }
          }
          .buttonStyle(QuietButton()).disabled(key.allSatisfy(\.isWhitespace))
          Button("اعمل مفتاح") {
            if let url = URL(string: "https://aistudio.google.com/apikey") { NSWorkspace.shared.open(url) }
          }
          .buttonStyle(QuietButton())
        }
      }
    }
    .task { hasKey = (try? secrets.get(.ai)) != nil }
  }

  private func change(_ work: () throws -> Void) {
    failure = nil
    do { try work() } catch { failure = "مش قادرين نوصل لمكان المفاتيح على الماك. جرّب تاني." }
    hasKey = (try? secrets.get(.ai)) != nil
  }
}

/// A suggestion beside the caption. Nothing changes until the user takes it.
struct CaptionSuggestion: View {
  @Binding var draft: ReelDraft
  private let secrets = SecretStore()
  @State private var hasKey = false
  @State private var suggestion: String?
  @State private var failure: String?
  @State private var isWorking = false

  var body: some View {
    Group {
      if hasKey {
        if let failure { WarningRow(text: failure) }
        if let suggestion {
          VStack(alignment: .leading, spacing: 8) {
            Text("اقتراح").font(.plex(13)).foregroundStyle(.token(.muted))
            Text(suggestion).font(.plex(15)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
              Button("استخدمه بدل المكتوب") {
                draft.reel.caption = suggestion
                self.suggestion = nil
              }
              Button("اقترح غيره") { ask() }
              Button("شيله") { self.suggestion = nil }
            }
            .buttonStyle(QuietButton())
          }
          .padding(14).frame(maxWidth: .infinity, alignment: .leading)
          .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
        } else {
          HStack(spacing: 12) {
            Button("اقترح كابشن") { ask() }.buttonStyle(QuietButton())
            if isWorking { ProgressView().controlSize(.small).accessibilityLabel("بنكتب اقتراح") }
          }
        }
      }
    }
    .disabled(isWorking)
    .task { hasKey = (try? secrets.get(.ai)) != nil }
  }

  private func ask() {
    guard let key = try? secrets.get(.ai) else { return }
    let reel = draft.reel
    (failure, isWorking) = (nil, true)
    Task {
      do {
        suggestion = try await CaptionWriter(key: key).suggest(
          title: reel.title, draft: reel.caption, keyword: reel.replyKeyword)
      } catch { failure = Failure.caption(error) }
      isWorking = false
    }
  }
}

extension Failure {
  static func caption(_ error: any Error) -> String {
    switch error {
    case CaptionError.badKey: "جوجل رفض المفتاح. امسحه من الإعدادات واعمل واحد جديد."
    case CaptionError.usedUp: "استخدامك المجاني عند جوجل خلص دلوقتي. جرّب تاني بعد شوية."
    case CaptionError.offline: "مش قادرين نوصل لجوجل. اتأكد من النت وجرّب تاني."
    default: "جوجل ما رجّعش رد المرة دي. غيّر الكلام شوية وجرّب تاني."
    }
  }
}
