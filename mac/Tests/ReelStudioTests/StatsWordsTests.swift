import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct StatsWordsTests {
  private let now = Date(timeIntervalSince1970: 1_798_545_600)
  private func numbers(_ values: [Int?], start: String = "2026-12-15") -> AccountNumbers {
    let first = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
    let day0 = try! first.parse(start)
    return AccountNumbers(
      media: [.init(id: "a", platform: .instagram, caption: "أول سطر\nتاني", at: "2026-01-01T00:00:00.000Z")],
      numbers: values.enumerated().map {
        .init(day: day0.addingTimeInterval(Double($0) * 86400).formatted(first), media: "a", views: $1)
      })
  }

  @Test func neverComparesWithoutSomethingFair() {
    let none = Stats(AccountNumbers(), files: [], period: .week, now: now)
    #expect(none.views.comparison == "مش متاح")
    let short = Stats(numbers([1, 2, 3], start: "2026-12-26"), files: [], period: .week, now: now)
    #expect(short.views.comparison.contains("لسه") && !short.views.comparison.contains("%"))
    let flat = Stats(numbers(Array(repeating: 5, count: 16), start: "2026-12-13"), files: [], period: .week, now: now)
    #expect(flat.views.comparison == "الفترة اللي قبلها: 0")
    let whole = Stats(numbers([0, 10, 20, 30, 40, 50, 60, 70, 90, 110, 130, 150, 170, 190, 210], start: "2026-12-14"), files: [], period: .week, now: now)
    #expect(whole.views.comparison == "زيادة 100%")
    // The chip has the number and an arrow, and only when it is fair.
    #expect(whole.views.percent == 100 && whole.views.beforeText == "70 في الفترة اللي قبلها")
    #expect([none, short, flat].allSatisfy { $0.views.percent == nil })
  }

  @Test func aDayThatWasNotMeasuredBreaksTheLine() {
    let stats = Stats(numbers([0, 1, nil, 3, 4], start: "2026-12-24"), files: [], period: .week, now: now)
    #expect(stats.views.stretches(\.value).map(\.count) == [1, 2] && stats.views.stretches(\.before).isEmpty)
    #expect(stats.best.first?.title == "أول سطر")
  }

  /// Under the chart, in Cairo or anywhere, a day has the name the service gave it.
  @Test func theDaysUnderTheChartAreTheServicesDays() {
    let views = Stats(numbers([0, 1, 2], start: "2026-12-26"), files: [], period: .month, now: now).views
    #expect(views.ticks.last.map(ArabicDate.short) == "28 ديسمبر" && (5...8).contains(views.ticks.count))
    #expect(views.ticks.allSatisfy { NumberDay.calendar.startOfDay(for: $0) == $0 })
  }

  @Test func thePeriodIsNamedByItsDays() {
    let views = Stats(numbers([0, 1, 2], start: "2026-12-26"), files: [], period: .week, now: now).views
    #expect(views.days == "22 ديسمبر - 28 ديسمبر")
    let last = views.points[6].date
    #expect(views.nearest(to: last.addingTimeInterval(23 * 3600)) == last && views.nearest(to: last.addingTimeInterval(-3600)) == last)
    #expect(views.nearest(to: last.addingTimeInterval(-13 * 3600)) == views.points[5].date)
  }

  /// Something wrong always has a way out, and nothing after it is called fine.
  @Test func healthNamesTheFirstThingThatIsWrong() throws {
    let status = try JSONDecoder().decode(ReplyStatus.self, from: Data(#"{"version": 1, "connected": true, "reels": 0}"#.utf8))
    let states: [Replies.State] =
      [.loading, .notInstalled, .notConnected, .unconfirmed(isSubscribed: true), .unconfirmed(isSubscribed: false), .unknown(isBehind: false)] + Replies.Stop.allCases.map { .stopped($0) }
    for state in states {
      let lines = HealthLine.all(state, page: nil)
      #expect(lines.count == 3 && lines.contains { $0.level != .good }, "\(state)")
      for line in lines where line.level == .bad { #expect(line.fix != nil, "\(state): \(line.title)") }
      let first = try #require(lines.firstIndex { $0.level != .good })
      if state == .stopped(.notUpdated) { continue }  // Instagram itself is fine then
      #expect(lines.suffix(from: first).allSatisfy { $0.level != .good }, "\(state)")
    }
    #expect(HealthLine.all(.working(status), page: .on).allSatisfy { $0.level == .good })
    let expired = HealthLine.all(.working(status), page: .expired)
    #expect(expired.last?.level == .bad && expired.last?.fix == .facebook)
  }

  /// The page can be connected and publish while nobody gets an answer there.
  @Test func healthSaysWhenThePageDoesNotAnswer() throws {
    let status = try JSONDecoder().decode(ReplyStatus.self, from: Data(#"{"version": 1, "connected": true, "reels": 0}"#.utf8))
    func line(_ state: Replies.FacebookState) -> HealthLine? {
      HealthLine.all(.working(status), page: .on, pageReplies: state).first { $0.title == "ردود فيسبوك" }
    }
    #expect(line(.off) == nil, "not turned on")
    #expect(line(.on)?.level == .good && line(.offline)?.level == .unknown)
    let fixes: [(Replies.FacebookState, Replies.State.Fix)] = [
      (.unheard, .pageSignals), (.needsMessages, .pageSignals), (.needsPermission, .facebook), (.needsInstagram, .facebook), (.needsPage, .facebook),
      (.expired, .facebook), (.needsService, .install),
    ]
    for (state, fix) in fixes { #expect(line(state)?.level == .bad && line(state)?.fix == fix, "\(state)") }
  }
}
