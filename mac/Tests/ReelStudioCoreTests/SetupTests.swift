import Foundation
import Testing

@testable import ReelStudioCore

@Suite struct SetupTests {
  @Test func stepsAreOverInOrderAndStayOver() throws {
    var setup = SetupProgress()
    #expect(setup.current == .account && setup.number == 1)
    setup.see(.account)
    #expect(setup.current == .service)
    setup.see(.instagram)
    #expect(setup.done == [.account, .service, .instagram] && setup.number == 4)
    setup.see(.service)
    #expect(setup.current == .test)
    setup.see(.test)
    #expect(setup.current == nil)
    let again = try JSONDecoder().decode(SetupProgress.self, from: JSONEncoder().encode(setup))
    #expect(again == setup)
  }

  @Test func theFeedIsReadCarefully() throws {
    let good = try #require(
      Feed(
        Data(
          #"{"version": "1.10", "download": "https://example.com/app.dmg", "videos": {"service": "https://example.com/v", "test": "http://example.com/v", "instagram": "javascript:x", "later": "https://example.com"}}"#
            .utf8), from: "example.com"))
    #expect(good.videos == [.service: URL(string: "https://example.com/v")!])
    for (old, isNew) in [("1.9", true), ("1.10", false), ("1.10.0", false), ("1.10.1", false), ("0.2.0", true), ("x", false)] {
      #expect((good.update(from: old) != nil) == isNew, "\(old)")
    }
    #expect(Feed(Data("<html>".utf8), from: "example.com") == nil)
    #expect(Feed(Data(#"{"version": "2.0", "download": "http://example.com"}"#.utf8), from: "example.com")?.update(from: "1.0") == nil)
    #expect(Feed(Data(#"{"version": "2.x", "download": "https://example.com"}"#.utf8), from: "example.com")?.version == nil)
  }

  /// Changing the file on the web must not be enough to hand every customer another app.
  @Test func anAppFromAnotherHostIsNotOffered() {
    let file = Data(#"{"version": "2.0", "download": "https://evil.example.net/app.dmg"}"#.utf8)
    #expect(Feed(file, from: "example.com")?.update(from: "1.0") == nil)
  }

  @Test func aVersionThatWasNotPaidForIsNotOffered() throws {
    let file = Data(#"{"version": "2.0", "download": "https://example.com/a", "built": "2027-06-01"}"#.utf8)
    let feed = try #require(Feed(file, from: "example.com"))
    #expect(feed.update(from: "1.0", paidUntil: NumberDay.date("2027-06-01")) != nil)
    #expect(feed.update(from: "1.0", paidUntil: NumberDay.date("2027-05-31")) == nil)
    let old = try #require(Feed(Data(#"{"version": "2.0", "download": "https://example.com/a"}"#.utf8), from: "example.com"))
    #expect(old.update(from: "1.0", paidUntil: .distantFuture) == nil, "no day given")
  }

  @Test func theFeedCanBeMissing() async {
    let gone = FakeHTTP { _, _ in .json("{}", 404) }
    let off = FakeHTTP { _, _ in .offline }
    #expect(await Feed.read(URL(string: "https://example.com")!, http: gone.http) == nil)
    #expect(await Feed.read(URL(string: "https://example.com")!, http: off.http) == nil)
  }

  /// It is pasted into a chat with a stranger.
  @Test func theReportHoldsNothingPrivate() async throws {
    try await withTemporaryDirectory { directory in
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let store = try ReelStore(directory: directory)
      let reel = Reel(
        title: "عنوان سري", videoPath: "media/secret/v.mp4", caption: "كلام سري", replyKeyword: "كلمةسرية",
        replyLink: URL(string: "https://secret.example.com/file"))
      let draft = try await store.save(ReelDraft(reel: reel, platforms: [.instagram], scheduledAt: now.addingTimeInterval(9)), at: now)
      let entry = try await store.approve(draft, at: now)
      try await store.markSent(entry.posts[0], at: now)
      var failed = RemotePost(id: entry.posts[0].id, attempt: entry.posts[0].attempt, state: .failed)
      failed.error = "https://secret.example.com/why"
      try await store.absorb([failed], at: now)
      let entries = ReelEntry.group(try await store.reels(), try await store.posts())
      let reply = ReplyLogEntry(id: 1, ruleID: UUID(), username: "secret.fan", comment: "سري", result: .fileSent, at: now)
      let report = ProblemReport(
        version: "1.0", system: "15.2", setup: SetupProgress(), states: [("Service", "working")], entries: entries,
        replies: [reply], now: now)
      for word in ["سري", "secret", "https", "@"] { #expect(!report.text.contains(word), "\(word)") }
      #expect(report.text.contains("failed 1") && report.text.contains("file_sent 1") && report.text.contains("Service: working"))
    }
  }
}
