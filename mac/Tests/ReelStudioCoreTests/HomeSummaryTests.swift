import Foundation
import Testing

@testable import ReelStudioCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private func post(_ reel: Reel, _ status: PostStatus, in hours: Double, on platform: Platform = .instagram) -> Post {
  Post(
    reelID: reel.id, platform: platform, status: status, scheduledAt: now.addingTimeInterval(hours * 3600),
    approvedAt: nil)
}

@Suite struct HomeSummaryTests {
  let a = sampleReel(title: "أ"), b = sampleReel(title: "ب")

  @Test func upcomingIsScheduledPostsSoonestFirst() {
    let summary = HomeSummary(
      reels: [a, b],
      posts: [post(a, .scheduled, in: 30), post(b, .scheduled, in: 2), post(b, .draft, in: 1, on: .facebook)], now: now)
    #expect(summary.upcoming.map(\.reel.title) == ["ب", "أ"])
    #expect(summary.needsYou.isEmpty)
  }

  /// Late, but still allowed to go out: it is not "coming", and it must not vanish from the screen.
  @Test(arguments: [0, -1]) func aPostWhoseTimePassedMovesToNeedsYou(hours: Double) {
    let summary = HomeSummary(reels: [a], posts: [post(a, .scheduled, in: hours)], now: now)
    #expect(summary.upcoming.isEmpty && summary.needsYou.count == 1)
  }

  @Test(arguments: PostStatus.allCases) func onlyStuckPostsNeedYou(status: PostStatus) {
    let summary = HomeSummary(reels: [a], posts: [post(a, status, in: 1)], now: now)
    #expect(summary.needsYou.isEmpty == ![.awaitingApproval, .failed, .missed, .unknown].contains(status))
  }

  /// Four platforms must not fill the list with one reel.
  @Test func platformsWithTheSameTimeAndStatusShareARow() {
    let summary = HomeSummary(
      reels: [a, b],
      posts: [
        post(a, .scheduled, in: 1, on: .tiktok), post(a, .scheduled, in: 1), post(b, .scheduled, in: 2),
        post(a, .scheduled, in: 3, on: .youtube), post(a, .failed, in: 1, on: .facebook),
      ], now: now)
    #expect(summary.upcoming.map(\.reel.title) == ["أ", "ب", "أ"])
    #expect(summary.upcoming.map(\.platforms) == [[.instagram, .tiktok], [.instagram], [.youtube]])
    #expect(summary.needsYou.map(\.platforms) == [[.facebook]])
  }

  @Test func postsWithoutAReelAreIgnored() {
    let summary = HomeSummary(
      reels: [], posts: [post(a, .scheduled, in: 1), post(a, .failed, in: 1), post(a, .published, in: 1)], now: now)
    #expect(summary.upcoming.isEmpty && summary.needsYou.isEmpty)
  }
}

private let calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "Africa/Cairo")!
  return c
}()
private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
  calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

@Suite struct ReelFilterTests {
  let reel = sampleReel()

  @Test(arguments: PostStatus.allCases) func everyStatusHasOneFilter(status: PostStatus) {
    let entry = ReelEntry(reel: reel, posts: [post(reel, status, in: 1)])
    #expect(ReelFilter.all.includes(entry, now: now))
    #expect(ReelFilter.unfinished.includes(entry, now: now) == [.draft, .awaitingApproval].contains(status))
    #expect(ReelFilter.problems.includes(entry, now: now) == [.failed, .missed, .unknown].contains(status))
  }

  @Test func anOverdueReelIsAProblemAndAnEmptyOneIsUnfinished() {
    let overdue = ReelEntry(reel: reel, posts: [post(reel, .scheduled, in: -1)])
    #expect(ReelFilter.problems.includes(overdue, now: now) && !ReelFilter.unfinished.includes(overdue, now: now))
    let empty = ReelEntry(reel: reel, posts: [])
    #expect(ReelFilter.unfinished.includes(empty, now: now))
  }
}

@Suite struct WeekTests {
  let a = sampleReel(title: "أ"), b = sampleReel(title: "ب")

  func week(_ posts: [(Reel, Date, Platform)], now: Date) -> [HomeSummary.Day] {
    let posts = posts.map {
      Post(reelID: $0.0.id, platform: $0.2, status: .scheduled, scheduledAt: $0.1, approvedAt: now)
    }
    return HomeSummary(reels: [a, b], posts: posts, now: now).week(now: now, calendar: calendar)
  }

  @Test func weekStartsTodayAndHasSevenDays() {
    let days = week([], now: date(28, 15))
    #expect(days.map { calendar.component(.day, from: $0.date) } == [28, 29, 30, 31, 1, 2, 3])
    #expect(days.flatMap { $0.reels }.isEmpty)
  }

  @Test func aPostNearMidnightLandsOnItsOwnDay() {
    let days = week([(a, date(25, 23, 59), .instagram), (b, date(26, 0, 1), .instagram)], now: date(25, 10))
    #expect(days[0].reels == [a] && days[1].reels == [b])
  }

  @Test func aReelOnTwoPlatformsShowsOnce() {
    let days = week([(a, date(26, 9), .instagram), (a, date(26, 10), .facebook)], now: date(25, 10))
    #expect(days[1].reels == [a])
  }

  /// Cairo skips midnight on Friday 30 April 2027.
  @Test func daylightSavingDoesNotSkipADay() {
    let now = date(28, 12, month: 4, year: 2027)
    let days = week([(a, date(30, 1, 30, month: 4, year: 2027), .instagram)], now: now)
    #expect(days.map { calendar.component(.day, from: $0.date) } == [28, 29, 30, 1, 2, 3, 4])
    #expect(days[2].reels == [a])
  }
}

@Suite struct ArabicDateTests {

  @Test func namesTheDay() {
    #expect(ArabicDate.day(date(25, 9), calendar: calendar) == "الجمعة، 25 ديسمبر")
    #expect(ArabicDate.weekday(date(25, 9), calendar: calendar) == "الجمعة")
  }

  @Test func saysTodayTomorrowThenTheDay() {
    let now = date(24, 23, 30)
    #expect(ArabicDate.text(date(24, 20, 30), now: now, calendar: calendar) == "النهارده، 8:30 م")
    #expect(ArabicDate.text(date(25, 0, 5), now: now, calendar: calendar) == "بكرة، 12:05 ص")
    #expect(ArabicDate.text(date(23, 9), now: now, calendar: calendar) == "امبارح، 9:00 ص")
    #expect(ArabicDate.text(date(26, 21), now: now, calendar: calendar) == "السبت 26 ديسمبر، 9:00 م")
  }
}
