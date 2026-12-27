import Foundation
import Testing

@testable import ReelStudioCore

private let now = Date(timeIntervalSince1970: 1_798_545_600)  // noon, 29 December 2026, UTC
private var cairo: Calendar {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "Africa/Cairo")!
  return calendar
}

/// One post a day going back, at an hour in Cairo, with views.
private func account(_ count: Int, platform: Platform = .instagram, hour: (Int) -> Int = { _ in 18 }, views: (Int) -> Int) -> AccountNumbers {
  var all = AccountNumbers()
  for index in 0..<count {
    let day = cairo.date(byAdding: .day, value: -index - 4, to: now)!
    let at = cairo.date(bySettingHour: hour(index), minute: 0, second: 0, of: day)!
    all.media.append(.init(id: "\(platform)\(index)", platform: platform, caption: "ريل \(index)", at: StoredDate.text(at)))
    var line = AccountNumbers.Line(day: "2026-12-28", media: "\(platform)\(index)", views: views(index))
    (line.reach, line.shares, line.saves) = (views(index), views(index) / 50, views(index) / 40)
    all.numbers.append(line)
  }
  return all
}

@Suite struct ResultsTests {
  @Test func aFewReelsSayNothing() {
    let time = BestTime(account(11) { $0 % 2 == 0 ? 100 : 9000 }, now: now, calendar: cairo)
    #expect(time.verdict == .few && time.bestPart == nil && time.next(after: now, calendar: cairo) == nil)
    #expect(BestTime(AccountNumbers(), now: now).verdict == .few)
  }

  @Test func aSteadyAccountHasNoBestTime() {
    let time = BestTime(account(30, hour: { $0 % 2 == 0 ? 9 : 21 }) { 1000 + $0 % 3 }, now: now, calendar: cairo)
    #expect(time.verdict == .same && time.parts.count == 2 && time.next(after: now, calendar: cairo) == nil)
  }

  @Test func nightsThatDoTwiceAsWellAreSaid() throws {
    let time = BestTime(account(30, hour: { $0 % 2 == 0 ? 9 : 21 }) { $0 % 2 == 0 ? 1000 : 2200 }, now: now, calendar: cairo)
    #expect(time.verdict == .clear && time.bestPart == .night && time.parts.first?.count == 15)
    let next = try #require(time.next(after: now, calendar: cairo))
    #expect(next > now && next.timeIntervalSince(now) < 86400 && cairo.component(.hour, from: next) == 21)
  }

  /// Views that have nothing to do with the time. A few may look lucky, and most must be told nothing.
  @Test func luckIsNotABestTime() {
    var random = BestTime.Dice(state: 1)
    let told = (0..<60).count { _ in
      let views = (0..<30).map { _ in Int(1000 * exp(Double.random(in: -1.5...1.5, using: &random))) }
      let hours = (0..<30).map { _ in [2, 9, 13, 18, 21].randomElement(using: &random)! }
      return BestTime(account(30, hour: { hours[$0] }) { views[$0] }, now: now, calendar: cairo).verdict == .clear
    }
    #expect(told <= 6, "\(told) of 60")
  }

  /// The same video on Facebook is not a second proof, and a post from yesterday is not a weak one.
  @Test func countsEachReelOnceAndOnlyWhenItWasSeen() {
    var both = account(10) { _ in 1000 }
    let page = account(10, platform: .facebook) { _ in 50 }
    (both.media, both.numbers) = (both.media + page.media, both.numbers + page.numbers)
    both.media.append(.init(id: "new", platform: .instagram, caption: "جديد", at: StoredDate.text(now.addingTimeInterval(-86400))))
    both.numbers.append(.init(day: "2026-12-28", media: "new", views: 3))
    #expect(BestTime(both, now: now, calendar: cairo).reels == 10 && Audit(both, now: now).count == 20)
  }

  @Test func followersOnlineAreShownInTheUsersOwnHours() throws {
    let start = Int(now.timeIntervalSince1970) / 3600 - 14 * 24
    let hours = (0..<14 * 24).map { offset -> [Int] in
      let hour = cairo.component(.hour, from: Date(timeIntervalSince1970: Double(start + offset) * 3600))
      return [start + offset, hour == 21 ? 500 : 100]
    }
    let online = try #require(OnlineHours(hours, calendar: cairo))
    #expect(online.peak.hour == 21 && online.most == 500 && online.grid.allSatisfy { $0[21] == 500 && $0[9] == 100 })
    #expect(OnlineHours(Array(hours.prefix(48)), calendar: cairo) == nil && OnlineHours([], calendar: cairo) == nil)
  }

  @Test func theAuditComparesWithTheUsual() throws {
    var numbers = account(12) { $0 == 0 ? 5000 : $0 == 11 ? 100 : 1000 }
    numbers.numbers[0].shares = 1  // seen by many, sent by nobody
    numbers.numbers[5].saves = 400
    let audit = Audit(numbers, now: now)
    #expect(audit.top.first?.media.id == "instagram0" && audit.top.first?.times == 5 && audit.bottom.first?.media.id == "instagram11")
    guard case .seenNotSent(1, let item) = audit.findings.first else { return #expect(Bool(false)) }
    #expect(item.media.id == "instagram0")
    #expect(audit.findings.contains { if case .mostSaved(let item) = $0 { item.media.id == "instagram5" } else { false } })
    #expect(Audit(account(4) { _ in 10 }, now: now).bottom.isEmpty, "with a few there is no worst")
    let text = Audit.summary(numbers, now: now)
    #expect(text.contains("5.0x") && text.contains("ريل 0") && text.split(separator: "\n").count == 12)
  }

  /// Clocks change in Cairo: the hour people see stays.
  @Test func aBatchKeepsItsHour() {
    let start = cairo.date(from: DateComponents(year: 2026, month: 4, day: 22, hour: 20))!
    let dates = Batch.dates(from: start, everyDays: 2, count: 4, calendar: cairo)
    #expect(dates.map { cairo.component(.hour, from: $0) } == [20, 20, 20, 20])
    #expect(dates.map { cairo.component(.day, from: $0) } == [22, 24, 26, 28])
  }

  @Test func ideasAreKeptInTheOrderOfWork() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let (old, planned, done) = (Idea(title: "قديمة", createdAt: now), Idea(title: "الأحد", day: "2027-01-03", createdAt: now), Idea(title: "خلصت", isDone: true, createdAt: now))
      for idea in [old, planned, done] { try await store.save(idea) }
      #expect(try await store.ideas() == [planned, old, done])
      var moved = old
      (moved.day, moved.title) = ("2027-01-01", "اتعدلت")
      try await store.save(moved)
      try await store.deleteIdea(done.id)
      try await store.finishIdea(done.id)
      #expect(try await store.ideas() == [moved, planned])
      #expect(Idea.name(of: now, calendar: cairo) == "2026-12-29")
    }
  }

  // MARK: A caption for one platform

  @Test func aPlatformCanHaveItsOwnCaption() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      var reel = Reel(title: "ر", videoPath: "v", caption: "للكل", createdAt: now)
      reel.captions = [.facebook: "لفيسبوك", .youtube: "  "]
      #expect([.instagram, .facebook, .youtube].map { reel.caption(for: $0) } == ["للكل", "لفيسبوك", "للكل"], "blank is not a caption")
      let draft = ReelDraft(reel: reel, platforms: [.instagram, .facebook], scheduledAt: now.addingTimeInterval(9000))
      let approved = try await store.approve(try await store.save(draft, at: now), at: now)
      #expect(approved.reel.captions == [.facebook: "لفيسبوك", .youtube: "  "])
      let upload = Upload(of: reel, until: now)
      #expect(Set(approved.posts.compactMap { $0.order(for: approved.reel, upload)?.caption }) == ["للكل", "لفيسبوك"])
      // Changing it is an edit like any other.
      var changed = approved.draft
      changed.reel.captions[.facebook] = "تاني"
      let edited = try await store.save(changed, at: now)
      #expect(edited.posts.allSatisfy { $0.status == .awaitingApproval })
    }
  }

  @Test func everyCaptionIsChecked() {
    var reel = Reel(title: "ر", videoPath: "v", caption: "تمام")
    reel.captions = [.facebook: String(repeating: "س", count: 2201), .youtube: "<3"]
    func problems(_ platforms: Set<Platform>) -> [ReelProblem] {
      ReelDraft(reel: reel, platforms: platforms, scheduledAt: now.addingTimeInterval(9000))
        .problems(video: VideoInfo(seconds: 30, width: 1080, height: 1920), now: now)
    }
    #expect(problems([.instagram]).isEmpty && problems([.instagram, .facebook]) == [.captionTooLong] && problems([.youtube]) == [.badYouTubeCaption])
  }
}
