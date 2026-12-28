import ReelStudioCore
import SwiftUI

/// One thing that has to work, and how it is.
struct HealthLine: Equatable {
  enum Level { case good, bad, unknown }
  let title: String
  let detail: String
  let level: Level
  let fix: Replies.State.Fix?

  var badge: Badge {
    switch level {
    case .good: Badge(text: "سليم", icon: .check, ground: .good, ink: .goodInk)
    case .bad: Badge(text: "محتاج حل", icon: .alert, ground: .bad, ink: .badInk)
    case .unknown: Badge(text: "مش معروف", icon: .help, ground: .warn, ink: .warnInk)
    }
  }

  /// Everything between a comment and its file, and between a reel and the people, in the order it breaks.
  static func all(_ state: Replies.State, page: Publisher.Page?) -> [HealthLine] {
    let service = "خدمتك على Cloudflare"
    func after(_ first: HealthLine) -> [HealthLine] {
      [first] + ["إنستجرام", "إشعارات إنستجرام"].map { HealthLine(title: $0, detail: "هيبان بعد حل اللي فوق.", level: .unknown, fix: nil) }
    }
    switch state {
    case .loading: return after(HealthLine(title: service, detail: "بنسألها.", level: .unknown, fix: nil))
    case .notInstalled: return after(HealthLine(title: service, detail: "لسه ما اتشغلتش.", level: .bad, fix: .install))
    case .unknown: return after(HealthLine(title: service, detail: "مش قادرين نوصلها. اتأكد من النت.", level: .unknown, fix: nil))
    case .stopped(.notOurs), .stopped(.keys), .stopped(.broken), .stopped(.silent):
      return after(HealthLine(title: service, detail: "محتاجة تتشغل تاني.", level: .bad, fix: .install))
    default: break
    }
    let isBehind = state == .stopped(.notUpdated)
    var lines = [
      HealthLine(
        title: service, detail: isBehind ? "شغالة، ولسه ما خدتش آخر كلمات. بنحاول كل دقيقة." : "شغالة.",
        level: isBehind ? .unknown : .good, fix: nil)
    ]
    let account: (String, Level, Replies.State.Fix?) =
      switch state {
      case .notConnected: ("لسه مش مربوط.", .bad, .connect)
      case .stopped(.expired): ("الربط انتهى.", .bad, .connect)
      case .stopped(.permission): ("ناقصه صلاحية عند Meta.", .bad, .connect)
      case .stopped(.instagram): ("مش بيرد على الخدمة. بنحاول كل 5 دقايق.", .unknown, nil)
      default: ("مربوط وبيرد.", .good, nil)
      }
    lines.append(HealthLine(title: "إنستجرام", detail: account.0, level: account.1, fix: account.2))
    let signals: (String, Level, Replies.State.Fix?) =
      switch state {
      case .working: ("بتوصل، فزرار الملف شغال.", .good, nil)
      case .stopped(.wrongSecret): ("بتترفض، لأن المفتاح السري مش مطابق.", .bad, .connect)
      case .unconfirmed: ("لسه ما وصلش ولا واحد. من غيرها زرار الملف مش هيشتغل.", .bad, .connect)
      default: ("هتبان بعد حل اللي فوق.", .unknown, nil)
      }
    lines.append(HealthLine(title: "إشعارات إنستجرام", detail: signals.0, level: signals.1, fix: signals.2))
    switch page {
    case .on?: lines.append(HealthLine(title: "صفحة فيسبوك", detail: "مربوطة.", level: .good, fix: nil))
    case .expired?:
      lines.append(HealthLine(title: "صفحة فيسبوك", detail: "الربط انتهى، فالريلز مش هتنزل عليها.", level: .bad, fix: .facebook))
    default: break  // not used, or not asked yet
    }
    return lines
  }
}

struct HealthCard: View {
  let model: AppModel

  var body: some View {
    let words = model.replies.state.words(now: model.now)
    let lines = HealthLine.all(model.replies.state, page: model.publisher.facebook)
    Card("فحص الحالة", .check) {
      ForEach(lines, id: \.title) { line in
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 0) {
            Text(line.title).font(.plex(15))
            Text(line.detail).font(.plex(13)).foregroundStyle(.token(.muted))
          }
          .accessibilityElement(children: .combine)
          Spacer(minLength: 0)
          line.badge
          if let fix = line.fix { Button(fix.title) { Task { await model.open(fix) } }.buttonStyle(QuietButton()) }
        }
        .frame(minHeight: 48)
      }
      if model.replies.state != .loading, words.fix != nil || !model.replies.state.isConnected { Note(words.detail) }
    }
  }
}
