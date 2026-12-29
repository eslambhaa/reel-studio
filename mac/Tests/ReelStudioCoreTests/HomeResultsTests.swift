import Foundation
import Testing

@testable import ReelStudioCore

private func day(_ text: String) -> Date { try! StoredDate.date("\(text)T12:00:00.000Z") }
private let now = day("2026-12-29")
private func media(_ id: String, _ platform: Platform, _ caption: String, _ date: String) -> AccountNumbers.Media {
  .init(id: id, platform: platform, caption: caption, at: "\(date)T10:00:00.000Z")
}

@Suite struct HomeResultsTests {
  private let numbers = AccountNumbers(
    media: [
      media("i1", .instagram, "إضاءة\nباقي الكلام", "2026-12-26"), media("f1", .facebook, "إضاءة\nكلام تاني", "2026-12-26"),
      media("y1", .youtube, "عنوان مختلف", "2026-12-26"), media("i2", .instagram, "مونتاج", "2026-12-24"),
      media("i0", .instagram, "إضاءة", "2026-10-01"), media("i3", .instagram, "", "2026-12-23"), media("f3", .facebook, "", "2026-12-23"),
    ],
    numbers: [
      .init(day: "2026-12-27", media: "i1", views: 800, comments: 5), .init(day: "2026-12-28", media: "i1", views: 1000, comments: 9),
      .init(day: "2026-12-28", media: "f1", views: 300, comments: 1), .init(day: "2026-12-28", media: "y1", views: 200),
      .init(day: "2026-12-27", media: "i2", views: 100, comments: 2), .init(day: "2026-12-28", media: "i2", views: 5000, comments: 4),
    ])

  /// The app knows its own reel on every platform. What went out without it is told by its first line.
  @Test func aReelIsOneResultOnAllItsPlatforms() throws {
    let reel = sampleReel(title: "إضاءة")
    func out(_ platform: Platform) -> Post { Post(reelID: reel.id, platform: platform, status: .published, scheduledAt: nil, approvedAt: nil) }
    var (onYouTube, onInstagram) = (out(.youtube), out(.instagram))
    (onYouTube.delivery.externalID, onInstagram.delivery.externalID) = ("y1", "i1")
    let all = ReelResult.all(numbers, entries: [ReelEntry(reel: reel, posts: [onInstagram, onYouTube])])
    let last = try #require(all.first)
    #expect(last.entry == reel.id && last.title == "إضاءة")
    #expect(last.places.map(\.platform) == [.instagram, .facebook, .youtube])
    #expect(last.places.map(\.views) == [1000, 300, 200])
    #expect(last.views == 1500 && last.comments == 10)
    #expect(all.map(\.mediaIDs).filter { $0.contains("i0") } == [["i0"]], "the same words months ago are another reel")
    #expect(all.count == 5, "two without a caption cannot be told to be one")
  }

  @Test func theBestOfTheWeekGainedTheMost() {
    let all = ReelResult.all(numbers, entries: [])
    #expect(ReelResult.best(of: all, in: Stats(numbers, files: [], period: .week, now: now))?.title == "مونتاج")
    #expect(ReelResult.best(of: all, in: Stats(AccountNumbers(), files: [], period: .week, now: now)) == nil)
  }

  @Test func comparingNeedsFiveOthersAndThreeDays() {
    #expect(ReelResult.all(numbers, entries: [])[0].times(numbers, now: now) == nil)
    var many = numbers
    for n in 1...6 {
      many.media.append(media("x\(n)", .instagram, "ريل \(n)", "2026-11-0\(n)"))
      many.numbers.append(.init(day: "2026-12-28", media: "x\(n)", views: 500))
    }
    #expect(ReelResult.all(many, entries: [])[0].times(many, now: now) == 2)
    #expect(ReelResult.all(many, entries: [])[0].times(many, now: day("2026-12-28")) == nil, "a new one always looks weak")
  }

  @Test func todayIsSinceMidnightHere() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Africa/Cairo")!
    func entry(_ id: Int, _ result: ReplyResult, _ at: Date) -> ReplyLogEntry { .init(id: id, ruleID: UUID(), username: "a\(id)", comment: "", result: result, at: at) }
    let log = [
      entry(1, .sent, now), entry(2, .answered, now), entry(3, .fileSent, now), entry(4, .failed, now), entry(5, .askedToFollow, now),
      entry(6, .sent, now.addingTimeInterval(-15 * 3600)),
    ]
    var counted = numbers
    counted.numbers.append(.init(day: "2026-12-29", media: "i1", views: 1100, comments: 12))
    let today = Today(log, counted, now: now, calendar: calendar)
    #expect(today.replies == 2 && today.files == 1 && today.comments == 3)
    #expect(Today(log, numbers, now: now, calendar: calendar).comments == nil, "not measured yet today")
  }
}
