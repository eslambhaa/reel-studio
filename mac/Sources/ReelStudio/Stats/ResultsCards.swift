import AppKit
import ReelStudioCore
import SwiftUI

extension BestTime.Part {
  var title: String {
    switch self {
    case .late: "بعد نص الليل"
    case .morning: "الصبح"
    case .noon: "الضهر"
    case .evening: "بعد العصر"
    case .night: "بالليل"
    }
  }
}

extension BestTime {
  static func dayName(_ weekday: Int) -> String {
    // 3 January 2027 is a Sunday, which is day 1.
    ArabicDate.weekday(Date(timeIntervalSince1970: 1_798_977_600 + Double(weekday - 1) * 86400), calendar: NumberDay.calendar)
  }

  /// "يوم الخميس بالليل"
  var when: String? {
    let parts = [bestDay.map { "يوم \(Self.dayName($0))" }, bestPart?.title].compactMap(\.self)
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  var text: String {
    switch verdict {
    case .few: "لسه بدري. عندنا \(reels) من 12 ريل عدّى عليهم 3 أيام. بعدها نقدر نفرّق بين ميعاد كويس وصدفة."
    case .same: "مفيش ميعاد كسبان بوضوح عندك، فانزل في الوقت اللي يناسبك. أول ثانيتين في الفيديو بيفرقوا أكتر من الساعة."
    case .clear:
      "ريلزك بتجيب أكتر لما تنزل \(when ?? ""). \(bestPart == nil ? "" : "هتلاقي الميعاد ده جاهز وانت بتجدول.")"
    }
  }
}

extension Double {
  /// "2.4x"
  var timesUsual: String { String(format: "%.1fx", self) }
}

struct BestTimeCard: View {
  let time: BestTime

  var body: some View {
    Card("أحسن ميعاد ليك", .clock) {
      Text(time.text).font(.plex(15)).fixedSize(horizontal: false, vertical: true)
      if time.verdict != .few {
        Note("كل ريل متقارن بالمعتاد عندك: 2.0x معناها ضعف المشاهدات المعتادة.")
        HStack(alignment: .top, spacing: 28) {
          rows(time.parts.map { ($0.key.title, $0.times, $0.count) }, best: time.bestPart != nil)
          rows(time.days.map { (BestTime.dayName($0.key), $0.times, $0.count) }, best: time.bestDay != nil)
        }
        .padding(.top, 6)
      }
    }
  }

  private func rows(_ rows: [(name: String, times: Double, count: Int)], best: Bool) -> some View {
    let most = rows.map(\.times).max() ?? 1
    return VStack(spacing: 10) {
      ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
        HStack(spacing: 10) {
          Text(row.name).font(.plex(13)).frame(width: 84, alignment: .leading)
          GeometryReader { place in
            Capsule().fill(.token(.fill))
              .overlay(alignment: .leading) {
                Capsule().fill(.token(.chart)).opacity(best && index == 0 ? 1 : 0.45).frame(width: max(10, place.size.width * row.times / most))
              }
          }
          .frame(height: 10)
          Text(row.times.timesUsual).font(.plex(13, .semibold)).frame(width: 40, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name): \(row.times.timesUsual) من المعتاد، \(row.count) ريل")
      }
    }
    .frame(maxWidth: .infinity)
  }
}

/// A week of hours: the darker, the more followers are online.
struct OnlineCard: View {
  let online: OnlineHours

  var body: some View {
    Card("متابعينك أونلاين إمتى", .eye) {
      Text("أكتر وقت: يوم \(BestTime.dayName(online.peak.day)) الساعة \(Self.hour(online.peak.hour)).").font(.plex(15))
      Grid(horizontalSpacing: 3, verticalSpacing: 3) {
        ForEach(0..<7, id: \.self) { day in
          GridRow {
            Text(BestTime.dayName(day + 1)).font(.plex(12)).foregroundStyle(.token(.muted)).gridColumnAlignment(.leading)
            ForEach(0..<24, id: \.self) { hour in
              let value = online.grid[day][hour]
              RoundedRectangle(cornerRadius: 4).fill(.token(.chart)).opacity(value.map { 0.08 + 0.92 * $0 / online.most } ?? 0)
                .frame(height: 22)
                .help("\(BestTime.dayName(day + 1)) \(Self.hour(hour)): \(value.map { Int($0).shown } ?? "ما اتقاسش")")
            }
          }
        }
        GridRow {
          Color.clear.frame(width: 1, height: 1)
          ForEach(0..<24, id: \.self) { hour in
            Text(hour % 6 == 0 ? Self.hour(hour) : "").font(.plex(12)).foregroundStyle(.token(.muted)).fixedSize().frame(maxWidth: .infinity)
          }
        }
      }
      .accessibilityHidden(true)  // the line above says what it shows
    }
  }

  private static func hour(_ hour: Int) -> String { ArabicDate.hour(MonthGrid.setting(hour: hour, minute: 0, of: .now)) }
}

extension Audit.Item {
  var title: String { media.caption.split(whereSeparator: \.isNewline).first.map(String.init) ?? "ريل من غير كابشن" }
}

extension Audit.Finding {
  var text: String {
    switch self {
    case .seenNotSent(1, let item): "«\(item.title)» جاب مشاهدات عالية، وقليلين بعتوه لحد. وصل للناس، بس ماحدش لقاه يستاهل يتبعت."
    case .seenNotSent(let count, let item): "\(count) ريلز جابوا مشاهدات عالية وقليلين بعتوهم لحد، زي «\(item.title)»."
    case .mostSent(let item): "أكتر ريل الناس بعتوه لبعض: «\(item.title)». اعمل منه جزء تاني."
    case .mostSaved(let item): "أكتر ريل الناس حفظوه: «\(item.title)». ده محتوى بيرجعوله."
    }
  }
}

struct AuditCard: View {
  let audit: Audit

  var body: some View {
    Card("إيه اللي شغال معاك", .eye) {
      if audit.count < 5 {
        Text("لسه بدري. لما يبقى عندك 5 ريلز عدّى عليهم 3 أيام، هنقارنهم ببعض هنا.")
          .font(.plex(15)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
      } else {
        ForEach(audit.findings, id: \.text) { finding in
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(.token(.chart)).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(finding.text).font(.plex(15)).fixedSize(horizontal: false, vertical: true)
          }
        }
        HStack(alignment: .top, spacing: 28) {
          list("الأحسن", audit.top)
          if !audit.bottom.isEmpty { list("الأضعف", audit.bottom) }
        }
        .padding(.top, 6)
      }
    }
  }

  private func list(_ title: String, _ items: [Audit.Item]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title).font(.plex(13)).foregroundStyle(.token(.muted)).padding(.bottom, 4)
      ForEach(items) { item in
        if item.id != items.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
        HStack(spacing: 10) {
          Text(item.title).font(.plex(15)).lineLimit(1)
          Spacer(minLength: 0)
          Text(item.times.timesUsual).font(.plex(15, .semibold))
        }
        .frame(minHeight: 42)
        .accessibilityElement(children: .combine)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Questions about the numbers, with the customer's own Google key. Not there without one.
struct LabCard: View {
  let model: AppModel
  private let secrets = SecretStore()
  @State private var hasKey = false
  @State private var question = ""
  @State private var failure: String?
  @State private var isWorking = false
  private static let examples = ["إيه أكتر نوع محتوى شغال معايا؟", "إيه المشترك في أنجح ريلزي؟", "أعمل إيه مختلف الأسبوع الجاي؟"]

  var body: some View {
    Group {
      if hasKey {
        Card("اسأل عن أرقامك", .help) {
          Note("السؤال، وأول سطر من كابشن ريلزك وأرقامها، وعدد متابعينك بيتبعتوا لجوجل بمفتاحك. مفيش أسماء ناس. في الخطة المجانية جوجل ممكن يستخدم الكلام ده في تحسين خدماته.")
          ForEach(Array(model.talk.enumerated()), id: \.offset) { _, line in
            Text(line.text).font(.plex(15)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
              .padding(.horizontal, 14).padding(.vertical, 10)
              .background(.token(line.isQuestion ? .fill : .card), in: .rect(cornerRadius: 14))
              .overlay { if !line.isQuestion { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) } }
          }
          if let failure { WarningRow(text: failure) }
          if model.talk.isEmpty {
            HStack(spacing: 8) { ForEach(Self.examples, id: \.self) { example in Button(example) { ask(example) }.buttonStyle(QuietButton()) } }
          }
          LabeledField(title: "سؤالك", text: $question, prompt: "مثلًا: ليه آخر ريل ما اتشافش؟")
          HStack(spacing: 12) {
            Button("اسأل") { ask(question) }.buttonStyle(PrimaryButton()).disabled(question.allSatisfy(\.isWhitespace))
            if !model.talk.isEmpty { Button("ابدأ من جديد") { model.talk = [] }.buttonStyle(QuietButton()) }
            if isWorking { ProgressView().controlSize(.small).accessibilityLabel("بيفكّر") }
          }
        }
        .disabled(isWorking)
      }
    }
    .task { hasKey = (try? secrets.get(.ai)) != nil }
  }

  private func ask(_ text: String) {
    guard let key = try? secrets.get(.ai) else { return }
    let talk = model.talk + [.init(isQuestion: true, text: text)]
    (failure, isWorking) = (nil, true)
    Task {
      do {
        let answer = try await CaptionWriter(key: key).answer(talk, numbers: Audit.summary(model.numbers, now: model.now))
        model.talk = talk + [.init(isQuestion: false, text: answer)]
        question = ""
      } catch { failure = Failure.caption(error) }
      isWorking = false
    }
  }
}
