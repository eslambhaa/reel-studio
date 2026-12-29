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

  private func entry(_ reel: Reel, _ ids: [Platform: String]) -> ReelEntry {
    ReelEntry(reel: reel, posts: ids.sorted { $0.value < $1.value }.map { platform, id in
      var post = Post(reelID: reel.id, platform: platform, status: .published, scheduledAt: nil, approvedAt: nil)
      post.delivery.externalID = id
      return post
    })
  }

  /// The app knows its own reel on every platform. What went out without it is told by its first line.
  @Test func aReelIsOneResultOnAllItsPlatforms() throws {
    let reel = sampleReel(title: "إضاءة")
    let all = ReelResult.all(numbers, entries: [entry(reel, [.instagram: "i1", .youtube: "y1"])])
    let last = try #require(all.first)
    #expect(last.entry == reel.id && last.title == "إضاءة")
    #expect(last.places.map(\.platform) == [.instagram, .facebook, .youtube])
    #expect(last.places.map(\.views) == [1000, 300, 200])
    #expect(last.views == 1500 && last.comments == 10)
    #expect(all.map(\.mediaIDs).filter { $0.contains("i0") } == [["i0"]], "the same words months ago are another reel")
    #expect(all.count == 5, "two without a caption cannot be told to be one")
  }

  @Test func whatTheAppKnowsIsStrongerThanTheWordsAndTheDays() {
    let (a, b) = (sampleReel(title: "أ"), sampleReel(title: "ب"))
    let same = AccountNumbers(media: [media("ia", .instagram, "سطر", "2026-12-26"), media("ib", .instagram, "سطر", "2026-12-25"), media("fb", .facebook, "سطر", "2026-12-25")])
    let two = ReelResult.all(same, entries: [entry(a, [.instagram: "ia"]), entry(b, [.instagram: "ib", .facebook: "fb"])])
    #expect(two.map(\.mediaIDs) == [["ia"], ["ib", "fb"]])
    let late = AccountNumbers(media: [media("ia", .instagram, "سطر", "2026-12-20"), media("fa", .facebook, "سطر", "2026-12-26")])
    #expect(ReelResult.all(late, entries: [entry(a, [.instagram: "ia", .facebook: "fa"])]).count == 1, "tried again after six days")
  }

  @Test func theBestOfTheWeekGainedTheMost() {
    let all = ReelResult.all(numbers, entries: [])
    #expect(ReelResult.best(of: all, in: Stats(numbers, files: [], period: .week, now: now))?.title == "مونتاج")
    #expect(ReelResult.best(of: all, in: Stats(AccountNumbers(), files: [], period: .week, now: now)) == nil)
  }

  @Test func comparingNeedsFiveOthersAndThreeDays() {
    #expect(ReelResult.all(numbers, entries: [])[0].times(among: Scored.all(numbers, now: now)) == nil)
    var many = numbers
    for n in 1...6 {
      many.media.append(media("x\(n)", .instagram, "ريل \(n)", "2026-11-0\(n)"))
      many.numbers.append(.init(day: "2026-12-28", media: "x\(n)", views: 500))
    }
    #expect(ReelResult.all(many, entries: [])[0].times(among: Scored.all(many, now: now)) == 2)
    #expect(ReelResult.all(many, entries: [])[0].times(among: Scored.all(many, now: day("2026-12-28"))) == nil, "a new one always looks weak")
  }

  @Test func todayIsSinceMidnightHere() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Africa/Cairo")!
    func entry(_ id: Int, _ result: ReplyResult, _ at: Date) -> ReplyLogEntry { .init(id: id, ruleID: UUID(), username: "a\(id)", comment: "", result: result, at: at) }
    let log = [
      entry(1, .sent, now), entry(2, .answered, now), entry(3, .fileSent, now), entry(4, .failed, now), entry(5, .askedToFollow, now),
      entry(6, .sent, now.addingTimeInterval(-15 * 3600)),
    ]
    #expect(Today(log, now: now, calendar: calendar) == Today(replies: 2, files: 1))
  }

  @Test func theCommentsOfTodayAreOnlyOfToday() {
    var counted = AccountNumbers(
      media: [media("i1", .instagram, "أ", "2026-12-20"), media("new", .instagram, "ب", "2026-12-29"), media("old", .instagram, "ج", "2026-01-01"), media("y1", .youtube, "أ", "2026-12-20")],
      numbers: [
        .init(day: "2026-12-28", media: "i1", comments: 5), .init(day: "2026-12-29", media: "i1", comments: 9), .init(day: "2026-12-29", media: "new", comments: 2),
        .init(day: "2026-12-29", media: "old", comments: 50), .init(day: "2026-12-28", media: "y1", comments: 1), .init(day: "2026-12-29", media: "y1", comments: 4),
      ])
    #expect(HomeNumbers.comments(on: now, counted) == 4 + 2 + 3)
    counted.numbers.removeAll { $0.media == "y1" && $0.day == "2026-12-28" }
    counted.numbers.append(.init(day: "2026-12-25", media: "y1", comments: 1))
    #expect(HomeNumbers.comments(on: now, counted) == nil, "YouTube's three are of four days")
    counted.numbers.removeAll { $0.day == "2026-12-29" && $0.media != "y1" }
    #expect(HomeNumbers.comments(on: now, counted) == nil)
  }

  @Test func aFileOfTodayCountsForItsReel() {
    let rule = UUID()
    let log = [ReplyLogEntry(id: 1, ruleID: rule, username: "a", comment: "", result: .fileSent, at: now)]
    #expect(HomeNumbers(numbers, files: [now], entries: [], log: log, now: now).files == [rule: 1])
  }
}
