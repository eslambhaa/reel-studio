import Foundation
import Testing

@testable import ReelStudioCore

/// Noon, 29 December 2026. `day(0)` is the 28th: the last one that is over.
private let now = Date(timeIntervalSince1970: 1_798_545_600)
private func day(_ ago: Int) -> String { NumberDay.name(NumberDay.adding(-ago - 1, to: now)) }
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
    #expect(short.points.map(\.before) == [nil, nil, nil, nil, 10, 10, 10], "each day is true by itself, and only the sum is not")
    let whole = Stats(numbers(from: 14), files: [], period: .week, now: now).views
    #expect(whole.totalBefore == 70 && whole.change == 0 && whole.points.allSatisfy { $0.before == 10 })
  }

  /// A hundred views every day, whatever happens to the measuring.
  @Test func aSteadyAccountIsNeverSaidToRiseOrFall() {
    func steady(_ days: [Int]) -> AccountNumbers {
      AccountNumbers(media: [media("a", daysAgo: 90)], numbers: days.map { line($0, "a", (60 - $0) * 100) })
    }
    let all = Array((-1...40).reversed())
    #expect(Stats(steady(all), files: [], period: .week, now: now).views.change == 0, "with today half measured")
    for missing in [[0, 1, 2, 3], [3], [8, 9, 10], [14]] {
      let views = Stats(steady(all.filter { !missing.contains($0) }), files: [], period: .week, now: now).views
      #expect(views.change == nil, "\(missing)")
    }
    #expect(Stats(steady(all.filter { $0 != 15 }), files: [], period: .week, now: now).views.change == 0)
  }

  @Test func aPostSeenLateBringsNoFalseDay() {
    let numbers = AccountNumbers(
      media: [media("old", daysAgo: 40), media("late", daysAgo: 12)],
      numbers: [line(6, "old", 10), line(5, "old", 20), line(2, "old", 20), line(2, "late", 80_000), line(1, "late", 80_050)])
    #expect(Stats(numbers, files: [], period: .week, now: now).views.total == 60)
  }

  @Test func withoutViewsTheLikesStillShow() {
    var numbers = AccountNumbers(media: [media("a", daysAgo: 3), media("b", daysAgo: 3)], numbers: [line(0, "a", nil), line(0, "b", nil)])
    (numbers.numbers[0].likes, numbers.numbers[1].likes) = (5, 500)
    let best = Stats(numbers, files: [], period: .week, now: now).best
    #expect(best.map(\.id) == ["b", "a"] && best[0].gained == nil && best[0].views == nil)
  }

  @Test func aMissingLastNumberDoesNotShrinkTheTotal() {
    let numbers = AccountNumbers(
      media: [media("a", daysAgo: 40)], numbers: [line(2, "a", 50_000), line(1, "a", 50_300), line(0, "a", nil)])
    #expect(Stats(numbers, files: [], period: .week, now: now).best.first?.views == 50_300)
  }

  @Test func commentsAreCountedLikeViews() {
    var numbers = AccountNumbers(media: [media("a", daysAgo: 40)], numbers: [line(2, "a", nil), line(1, "a", nil), line(0, "a", nil)])
    (numbers.numbers[0].comments, numbers.numbers[1].comments, numbers.numbers[2].comments) = (50, 57, 60)
    let stats = Stats(numbers, files: [], period: .week, now: now)
    var fallen = numbers
    (fallen.numbers[0].comments, fallen.numbers[1].comments, fallen.numbers[2].comments) = (100, 60, 75)
    #expect(Stats(fallen, files: [], period: .week, now: now).comments.total == 15, "deleted ones do not hide the new")
    #expect(stats.comments.total == 10 && stats.comments.points.suffix(2).map(\.value) == [7, 3] && stats.views.total == nil)
  }

  /// Followers and files are Instagram's, so a page has none, and that is not zero.
  @Test func onePlatformAtATime() {
    let page = AccountNumbers.Media(id: "p", platform: .facebook, at: "\(day(40))T09:00:00.000Z")
    let numbers = AccountNumbers(
      days: [.init(day: day(1), followers: 10), .init(day: day(0), followers: 12)], media: [media("a", daysAgo: 40), page],
      numbers: [line(1, "a", 100), line(0, "a", 130), line(1, "p", 5), line(0, "p", 6)])
    func stats(_ platform: Platform?) -> Stats { Stats(numbers, files: [now.addingTimeInterval(-86400)], period: .week, platform: platform, now: now) }
    #expect([stats(nil), stats(.instagram), stats(.facebook)].map(\.views.total) == [31, 30, 1])
    #expect(stats(.facebook).followers.total == nil && stats(.facebook).files.total == nil && stats(.instagram).files.total == 1)
    #expect(stats(.facebook).best.map(\.id) == ["p"])
  }

  /// Someone who writes twice is one person, and one who wrote on two reels came twice.
  @Test func theWayFromACommentToTheFile() {
    let (one, two) = (UUID(), UUID())
    func entry(_ id: Int, _ rule: UUID, _ name: String, _ result: ReplyResult, daysAgo: Double = 1) -> ReplyLogEntry {
      ReplyLogEntry(id: id, ruleID: rule, username: name, comment: "", result: result, at: now.addingTimeInterval(-daysAgo * 86400))
    }
    let log = [
      entry(1, one, "a", .sent), entry(2, one, "a", .askedToFollow), entry(3, one, "a", .fileSent), entry(4, one, "a", .fileSent),
      entry(5, one, "b", .sent), entry(6, one, "c", .failed), entry(7, two, "a", .fileSent), entry(8, one, "old", .fileSent, daysAgo: 9),
      entry(9, one, "", .fileSent), entry(10, one, "today", .sent, daysAgo: 0),
    ]
    let journey = Journey(log, period: .week, now: now)
    #expect([journey.wrote, journey.messaged, journey.got] == [4, 3, 3] && journey.files == [one: 2, two: 1], "one of them without a name")
    #expect(Journey([], period: .week, now: now).wrote == 0)
  }

  @Test func followersCanGoDown() {
    let numbers = AccountNumbers(days: [
      .init(day: day(2), followers: 100), .init(day: day(1), followers: 110), .init(day: day(0), followers: 104),
    ])
    let followers = Stats(numbers, files: [], period: .week, now: now).followers
    #expect(followers.total == 4 && followers.points.suffix(2).map(\.value) == [10, -6])
  }

  @Test func everyPlatformsFollowersCount() {
    let numbers = AccountNumbers(days: [
      .init(day: day(1), followers: 100), .init(day: day(0), followers: 110),
      .init(day: day(1), followers: 5000, platform: .youtube), .init(day: day(0), followers: 5010, platform: .youtube),
      .init(day: day(0), followers: 900, platform: .facebook),
    ])
    func total(_ platform: Platform?) -> Int? { Stats(numbers, files: [], period: .week, platform: platform, now: now).followers.total }
    #expect(total(nil) == 20 && total(.instagram) == 10 && total(.youtube) == 10 && total(.facebook) == nil)
  }

  /// The app began to count two days ago. The platforms know what was before.
  @Test func theDaysBeforeTheAppComeFromThePlatforms() {
    let video = AccountNumbers.Media(id: "v", platform: .youtube, at: "\(day(300))T09:00:00.000Z")
    var numbers = AccountNumbers(
      days: [.init(day: day(1), followers: 100), .init(day: day(0), followers: 110)],
      media: [media("a", daysAgo: 300), video],
      numbers: [line(1, "a", 5000), line(0, "a", 5040), line(0, "v", 700)])
    numbers.past = [
      .init(platform: .instagram, day: day(2), views: 30, followers: 4), .init(platform: .instagram, day: day(1), views: 20, followers: 3),
      .init(platform: .instagram, day: day(0), views: 999, followers: 999),  // counted already
      .init(platform: .youtube, day: day(200), views: 8, followers: 1), .init(platform: .youtube, day: day(1), views: 6, followers: 2), .init(platform: .youtube, day: day(0), views: 7, followers: nil),
    ]
    func stats(_ platform: Platform? = nil, _ period: Stats.Period = .week) -> Stats { Stats(numbers, files: [], period: period, platform: platform, now: now) }
    #expect(stats(.instagram).views.points.suffix(4).map(\.value) == [nil, 30, 20, 40])
    #expect(stats(.instagram).followers.points.suffix(3).map(\.value) == [4, 3, 10])
    #expect(stats().views.points.suffix(3).map(\.value) == [30, 26, 47])
    #expect(stats().followers.points.suffix(3).map(\.value) == [4, 5, 10])
    let all = stats(nil, .all)
    #expect(all.views.points.count == 201 && all.views.points.first?.value == 8 && all.views.total == 111 && all.views.totalBefore == nil)
    #expect(all.best.map(\.gained) == [5040, 700], "all that they have")
    #expect(Stats(AccountNumbers(), files: [], period: .all, now: now).views.total == nil)
  }

  @Test func totalsAreOfEverythingNow() {
    let video = AccountNumbers.Media(id: "v", platform: .youtube, at: "\(day(9))T09:00:00.000Z")
    let numbers = AccountNumbers(
      days: [.init(day: day(1), followers: 100), .init(day: day(0), followers: nil), .init(day: day(0), followers: 50, platform: .youtube, views: 9000)],
      media: [media("a", daysAgo: 9), media("gone", daysAgo: 9), video],
      numbers: [line(8, "gone", 70), line(1, "a", 10), line(0, "a", 30), line(0, "v", 40)])
    let totals = Totals(numbers)
    #expect(totals.rows == [
      .init(platform: .instagram, followers: 100, views: 30, posts: 1), .init(platform: .youtube, followers: 50, views: 9000, posts: 1),
    ].sorted { Platform.allCases.firstIndex(of: $0.platform)! < Platform.allCases.firstIndex(of: $1.platform)! })
    #expect(totals.followers == 150 && totals.views == 9030)
    #expect(Totals(AccountNumbers()).rows.isEmpty && Totals(AccountNumbers()).views == nil)
  }

  @Test func anotherPageStartsItsOwnNumbersAndTheRestStays() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      #expect(try await store.startNumbers(for: "1") == false)
      _ = try await store.startNumbers(forPage: "900")
      let reel = AccountNumbers.Media(id: "f", platform: .facebook, at: "\(day(1))T09:00:00.000Z")
      var numbers = AccountNumbers(days: [.init(day: day(0), followers: 7)], media: [media("a", daysAgo: 1), reel], numbers: [line(0, "a", 1), line(0, "f", 2)])
      numbers.pageDays = [.init(day: day(0), followers: 70)]
      numbers.past = [.init(platform: .facebook, day: day(3), views: 5, followers: nil), .init(platform: .instagram, day: day(3), views: 6, followers: 1)]
      try await store.absorb(numbers)
      #expect(Totals(try await store.numbers(at: now)).rows.count == 2)
      #expect(try await store.startNumbers(forPage: "900") == false)
      #expect(try await store.numbers(at: now).past?.count == 2)
      #expect(try await store.startNumbers(forPage: "901"))
      #expect(try await store.numbers(at: now).past?.map(\.platform) == [.instagram])
      #expect(Totals(try await store.numbers(at: now)).rows.map(\.platform) == [.instagram])
    }
  }

  @Test func filesAreCountedFromTheFirstOne() {
    let yesterday = now.addingTimeInterval(-86400)
    let files = [now, yesterday, yesterday.addingTimeInterval(-60), yesterday.addingTimeInterval(-2 * 86400)]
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
      #expect(read.numbers == [line(400, "a", 1), line(0, "a", 9)] && read.media == [media("a", daysAgo: 1)])
      #expect(read.days == [.init(day: day(0), followers: nil, platform: .instagram)])
      #expect(try await store.lastNumberDay() == day(0))
      #expect(try await store.startNumbers(for: "1") == false)
      #expect(try await store.startNumbers(for: "1") == false)
      #expect(try await store.startNumbers(for: nil) == false)
      #expect(try await store.startNumbers(for: "2"))
      let none = try await store.numbers(at: now)
      #expect(none.numbers.isEmpty && none.days.isEmpty && none.media.isEmpty)
      let sent = ReplyLogEntry(id: 1, ruleID: UUID(), username: "", comment: "", result: .fileSent, at: now)
      let other = ReplyLogEntry(id: 2, ruleID: UUID(), username: "", comment: "", result: .sent, at: now)
      try await store.add([sent, other])
      #expect(try await store.filesSent(since: now.addingTimeInterval(-5)) == [now])
      #expect(try await store.replyLog(since: now.addingTimeInterval(-5)).map(\.id) == [2, 1])
      #expect(try await store.replyLog(since: now.addingTimeInterval(5)).isEmpty)
    }
  }
}
