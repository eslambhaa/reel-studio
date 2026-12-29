import AppKit
import ReelStudioCore
import SwiftUI

/// What came of pressing «حدّث», in one line and a half.
struct News: Equatable {
  let id = UUID()
  let isBad: Bool
  let title: String
  let detail: String

  static func notSaved(_ why: String) -> News { News(isBad: true, title: "التعديل لسه ما اتبعتش", detail: why) }
  static var stale: News { News(isBad: true, title: "مش قادرين نقرا بياناتك دلوقتي", detail: "هنحاول تاني لوحدنا كل دقيقة.") }

  /// What was changed: a message people get, or something else.
  enum Sent { case message, other }

  /// "Working" is said only of a message, and only when the service has it, knows it and is answering.
  @MainActor static func of(_ replies: Replies, sent: Sent?, came: Int, missing: [String] = [], now: Date) -> News {
    func good(_ title: String, _ detail: String) -> News {
      News(isBad: false, title: title, detail: ([detail] + missing).joined(separator: " "))
    }
    switch replies.state {
    case .unknown:
      return News(
        isBad: true, title: "مفيش اتصال دلوقتي",
        detail: replies.isBehind ? "تعديلك محفوظ على الجهاز، وهيتبعت لوحده أول ما النت يرجع والتطبيق مفتوح." : "هنحاول تاني لوحدنا كل دقيقة.")
    case .stopped:
      let words = replies.state.words(now: now)
      return News(isBad: true, title: words.title, detail: (replies.isBehind ? "تعديلك محفوظ على الجهاز. " : "") + words.detail)
    case .loading, .notInstalled, .notConnected:
      return sent != nil
        ? good("تعديلك اتحفظ", "هيشتغل أول ما الردود تتربط من صفحة الحسابات.")
        : good("اتحدّث", "الردود لسه مش مربوطة. اربطها من صفحة الحسابات.")
    case .working, .unconfirmed:
      if !replies.refused.isEmpty {
        return News(isBad: true, title: "فيه رد مش شغال", detail: "الخدمة مش قابلة الكلمة أو الرابط بتاعه. هتلاقيه متعلّم في صفحة الردود.")
      }
      guard let sent else { return good(missing.isEmpty ? "كل حاجة متحدّثة" : "اتحدّث", self.replies(came)) }
      if case .working = replies.state, sent == .message, !replies.hasNewerService {
        return good("تعديلك شغال من دلوقتي", "أي رسالة جديدة هتطلع بيه. \(self.replies(came))")
      }
      return good("تعديلك وصل لخدمتك", self.replies(came))
    }
  }

  /// People the service answered.
  static func replies(_ count: Int) -> String {
    switch count {
    case 0: "مفيش ردود جديدة."
    case 1: "خدمتك ردت على شخص جديد."
    case 2: "خدمتك ردت على شخصين جداد."
    case 3...10: "خدمتك ردت على \(count) أشخاص جداد."
    default: "خدمتك ردت على \(count) شخص جديد."
    }
  }
}

struct RefreshButton: View {
  let model: AppModel
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    Button {
      Task { await model.refresh() }
    } label: {
      VStack(spacing: 4) {
        icon
          .overlay(alignment: .topLeading) {
            Circle().fill(.token(.chart)).frame(width: 9, height: 9).offset(x: -7, y: -3)
              .scaleEffect(model.hasUnsent ? 1 : 0).animation(Motion.selection(reduced: reduced), value: model.hasUnsent)
          }
        Text(model.isRefreshing ? "بنحدّث" : "حدّث").font(.plex(13))
      }
      .foregroundStyle(.token(.fg))
      .frame(maxWidth: .infinity)
      .padding(.vertical, 10)
      .contentShape(.rect(cornerRadius: 20))
    }
    .buttonStyle(.bare(20))
    .disabled(model.isRefreshing || model.library == nil)
    .help(model.hasUnsent ? "فيه تعديل لسه ما اتبعتش" : "ابعت تعديلاتك وهات الجديد")
    .accessibilityLabel(model.isRefreshing ? "بنحدّث" : model.hasUnsent ? "حدّث، فيه تعديل لسه ما اتبعتش" : "حدّث")
  }

  @ViewBuilder private var icon: some View {
    if model.isRefreshing && !reduced {
      TimelineView(.animation) { time in
        IconView(.reload).rotationEffect(.degrees(time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) * 400))
      }
    } else {
      IconView(.reload)
    }
  }
}

/// Beside the button. It goes by itself: a problem stays longer, and is also said on the page it belongs to.
struct NewsNote: View {
  let model: AppModel
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    ZStack {
      if let news = model.news {
        HStack(alignment: .top, spacing: 10) {
          IconView(news.isBad ? .alert : .check, size: 22)
          VStack(alignment: .leading, spacing: 0) {
            Text(news.title).font(.plex(15, .semibold))
            Text(news.detail).font(.plex(13)).fixedSize(horizontal: false, vertical: true)
          }
        }
        .foregroundStyle(.token(.card))
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(.token(.fg), in: .rect(cornerRadius: 16))
        .frame(maxWidth: 360, alignment: .leading)
        .accessibilityElement(children: .combine)
        .onTapGesture { model.news = nil }
        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 8)))
        .task(id: news.id) {
          AccessibilityNotification.Announcement("\(news.title). \(news.detail)").post()
          try? await Task.sleep(for: .seconds(news.isBad ? 9 : 4.5))
          if !Task.isCancelled, model.news?.id == news.id { model.news = nil }
        }
      }
    }
    .animation(Motion.selection(reduced: reduced), value: model.news)
  }
}
