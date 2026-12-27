import Foundation
import Testing

@testable import ReelStudioCore

/// Noon, 28 December 2026.
private let now = Date(timeIntervalSince1970: 1_798_459_200)
private func day(_ ago: Int) -> String { NumberDay.name(NumberDay.adding(-ago, to: now)) }
private func media(_ id: String, daysAgo: Int) -> AccountNumbers.Media {
  AccountNumbers.Media(id: id, platform: .instagram, at: "\(day(daysAgo))T09:00:00.000Z")
}
private func line(_ ago: Int, _ id: String, _ views: Int?) -> AccountNumbers.Line {
  AccountNumbers.Line(day: day(ago), media: id, views: views)
}

@Suite struct StatsTests {
  @Test func countsWhatWasGainedEachDay() {
    let numbers = AccountNumbers(
      media: [media("a", daysAgo: 40)], numbers: [line(3, "a", 1000), line(2, "a", 1100), line(1, "a", 1100), line(0, "a", 1250)])
    let views = Stats(numbers, files: [], period: .week, now: now).views
    #expect(views.points.map(\.value) == [nil, nil, nil, nil, 100, 0, 150])
    #expect(views.total == 250)
    #expect(views.points.last?.date == NumberDay.date(day(0)))
  }

  /// A thousand views from before the app are not this week's.
  @Test func anOldPostStartsFromZeroAndANewOneCountsWhole() {
    let numbers = AccountNumbers(
      media: [media("old", daysAgo: 40), media("new", daysAgo: 1)],
      numbers: [line(2, "old", 1000), line(1, "old", 1010), line(1, "new", 300)])
    let stats = Stats(numbers, files: [], period: .week, now: now)
    #expect(stats.views.total == 310)
    #expect(stats.best.map(\.id) == ["new", "old"] && stats.best.map(\.gained) == [300, 10])
    #expect(stats.best.last?.views == 1010)
  }

  @Test func aDeletedPostOrASmallerNumberTakesNothingAway() {
    let numbers = AccountNumbers(
      media: [media("a", daysAgo: 40), media("b", daysAgo: 40)],
      numbers: [line(3, "a", 100), line(2, "a", 200), line(3, "b", 50), line(2, "b", 60), line(1, "b", 40), line(0, "b", 70)])
    let views = Stats(numbers, files: [], period: .week, now: now).views
    #expect(views.total == 120)
    #expect(views.points.suffix(3).map(\.value) == [110, 0, 10])
  }

  @Test func nothingMeasuredIsNotZero() {
    let numbers = AccountNumbers(media: [media("a", daysAgo: 9)], numbers: [line(1, "a", nil), line(0, "a", nil)])
    let stats = Stats(numbers, files: [], period: .week, now: now)
    #expect(stats.views.total == nil && stats.views.points.allSatisfy { $0.value == nil })
    #expect(stats.files.total == nil && stats.followers.total == nil && stats.best.isEmpty)
  }

  @Test func comparesOnlyWithAWholePeriod() {
    func numbers(from first: Int) -> AccountNumbers {
      AccountNumbers(
        media: [media("a", daysAgo: 90)], numbers: (0...first).reversed().map { line($0, "a", (first - $0) * 10) })
    }
    let short = Stats(numbers(from: 10), files: [], period: .week, now: now).views
    #expect(short.total == 70 && short.totalBefore == nil && short.change == nil)
    #expect(short.points.allSatisfy { $0.before == nil })
    let whole = Stats(numbers(from: 14), files: [], period: .week, now: now).views
    #expect(whole.totalBefore == 70 && whole.change == 0 && whole.points.allSatisfy { $0.before == 10 })
  }

  @Test func followersCanGoDown() {
    let numbers = AccountNumbers(days: [
      .init(day: day(2), followers: 100), .init(day: day(1), followers: 110), .init(day: day(0), followers: 104),
    ])
    let followers = Stats(numbers, files: [], period: .week, now: now).followers
    #expect(followers.total == 4 && followers.points.suffix(2).map(\.value) == [10, -6])
  }

  @Test func filesAreCountedFromTheFirstOne() {
    let files = [now, now.addingTimeInterval(-60), now.addingTimeInterval(-2 * 86400)]
    let series = Stats(AccountNumbers(), files: files, period: .week, now: now).files
    #expect(series.points.map(\.value) == [nil, nil, nil, nil, 1, 0, 2] && series.total == 3)
  }

  @Test func theStoreKeepsTheLastWordForADay() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      #expect(try await store.lastNumberDay() == "2026-01-01")
      var first = line(0, "a", 5)
      first.likes = 2
      try await store.absorb(
        AccountNumbers(days: [.init(day: day(0), followers: nil)], media: [media("a", daysAgo: 1)], numbers: [line(400, "a", 1), first]))
      try await store.absorb(AccountNumbers(numbers: [line(0, "a", 9)]))
      let read = try await store.numbers(at: now)
      #expect(read.numbers == [line(0, "a", 9)] && read.media == [media("a", daysAgo: 1)])
      #expect(read.days == [.init(day: day(0), followers: nil)])
      #expect(try await store.lastNumberDay() == day(0))
      let sent = ReplyLogEntry(id: 1, ruleID: UUID(), username: "", comment: "", result: .fileSent, at: now)
      let other = ReplyLogEntry(id: 2, ruleID: UUID(), username: "", comment: "", result: .sent, at: now)
      try await store.add([sent, other])
      #expect(try await store.filesSent(since: now.addingTimeInterval(-5)) == [now])
    }
  }
}
