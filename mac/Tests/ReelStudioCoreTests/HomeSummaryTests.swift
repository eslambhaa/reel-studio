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

  @Test func aReelOnTwoPlatformsCountsOnce() {
    let summary = HomeSummary(
      reels: [a, b],
      posts: [post(a, .published, in: -1), post(a, .published, in: -1, on: .facebook), post(b, .scheduled, in: 1)], now: now)
    #expect(summary.publishedReels == 1)
  }

  @Test func postsWithoutAReelAreIgnored() {
    let summary = HomeSummary(
      reels: [], posts: [post(a, .scheduled, in: 1), post(a, .failed, in: 1), post(a, .published, in: 1)], now: now)
    #expect(summary.upcoming.isEmpty && summary.needsYou.isEmpty && summary.publishedReels == 0)
  }
}

@Suite struct ArabicDateTests {
  let calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Africa/Cairo")!
    return c
  }()
  func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
  }

  @Test func saysTodayTomorrowThenTheDay() {
    let now = date(24, 23, 30)
    #expect(ArabicDate.text(date(24, 20, 30), now: now, calendar: calendar) == "النهارده، 8:30 م")
    #expect(ArabicDate.text(date(25, 0, 5), now: now, calendar: calendar) == "بكرة، 12:05 ص")
    #expect(ArabicDate.text(date(23, 9), now: now, calendar: calendar) == "امبارح، 9:00 ص")
    #expect(ArabicDate.text(date(26, 21), now: now, calendar: calendar) == "السبت 26 ديسمبر، 9:00 م")
  }
}
