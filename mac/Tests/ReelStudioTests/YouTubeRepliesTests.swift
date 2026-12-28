import Foundation
import Testing
import os

@testable import ReelStudio
@testable import ReelStudioCore

@MainActor @Suite struct YouTubeRepliesTests {
  private struct Said {
    var id: String
    var video = "V1"
    var author = "P1"
    var text = "عايز الدليل"
    var at = Date.now
    var answeredBy: String?
  }
  private struct World {
    var said: [Said] = []
    var sent: [String] = []
    var reads = 0
    var refusal: FakeHTTP.Answer?
  }
  private static let scope = "https://www.googleapis.com/auth/youtube.force-ssl"

  /// One reel that is out on channel A as V1, with a word and a file.
  private func with(
    answersAll: Bool = false, scope: String? = scope,
    _ body: @MainActor (YouTubeReplies, OSAllocatedUnfairLock<World>, ReelStore, @escaping @MainActor (Date) async -> Void, UserDefaults) async throws -> Void
  ) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let suite = "reelstudio-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: directory)
      UserDefaults.discard(suite)
    }
    let store = try ReelStore(directory: directory)
    var reel = Reel(title: "ر", videoPath: "v", replyKeyword: "دليل", replyLink: URL(string: "https://example.com/a"))
    reel.answersAll = answersAll
    let draft = try await store.save(ReelDraft(reel: reel, platforms: [.youtube]), at: .now)
    try await store.publishForTests(draft.posts[0].id, as: "V1", account: "A")
    let world = OSAllocatedUnfairLock(initialState: World())
    let http = FakeHTTP { call, _ in
      if call.path == "/token" { return .json(#"{"access_token": "T"}"#) }
      return world.withLock { world in
        if call.method == "POST" {
          if let refusal = world.refusal { return refusal }
          world.sent.append(call.body)
          return .json("{}")
        }
        world.reads += 1
        let items = world.said.map { said -> [String: Any] in
          func comment(_ id: String, _ author: String, _ text: String) -> [String: Any] {
            ["id": id, "snippet": ["textDisplay": text, "authorChannelId": ["value": author], "publishedAt": said.at.formatted(.iso8601)]]
          }
          var thread: [String: Any] = ["snippet": ["videoId": said.video, "canReply": true, "topLevelComment": comment(said.id, said.author, said.text)]]
          if let by = said.answeredBy { thread["replies"] = ["comments": [comment("r", by, "رد")]] }
          return thread
        }
        return .json(String(decoding: try! JSONSerialization.data(withJSONObject: ["items": items]), as: UTF8.self))
      }
    }.http
    var keys = YouTubeKeys(clientID: "c", clientSecret: "s", refreshToken: "r", channel: "ق", channelID: "A")
    keys.scope = scope
    let replies = YouTubeReplies()
    let step: @MainActor (Date) async -> Void = { now in await replies.step(keys, in: store, http: http, defaults: defaults, now: now) }
    try await body(replies, world, store, step, defaults)
  }

  @Test func theFileGoesUnderTheWordOnceForEachPerson() async throws {
    try await with { replies, world, _, step, defaults in
      let start = Date.now.addingTimeInterval(-3600)
      world.withLock { $0.said = [Said(id: "c1")] }
      await step(start)
      #expect(world.withLock(\.reads) == 0 && replies.state == .off, "off until it is turned on")
      defaults.set(true, forKey: Extra.youTube.key)
      world.withLock {
        $0.said = [
          Said(id: "old", author: "P0", at: start.addingTimeInterval(-60)), Said(id: "c1"), Said(id: "c2"),
          Said(id: "none", author: "P2", text: "جميل"), Said(id: "own", author: "A"), Said(id: "done", author: "P3", answeredBy: "A"),
          Said(id: "friend", author: "P4", answeredBy: "P5"), Said(id: "elsewhere", video: "V2", author: "P6"),
        ]
      }
      await step(start)
      await step(.now)
      let sent = world.withLock(\.sent)
      #expect(sent.count == 2 && sent.allSatisfy { $0.contains("example.com") })
      #expect(sent.contains { $0.contains("friend") } && sent.contains { $0.contains("c1") || $0.contains("c2") })
      #expect(replies.state == .on(answered: 2))
    }
  }

  @Test func anyCommentWhenTheReelSaysSo() async throws {
    try await with(answersAll: true) { _, world, _, step, defaults in
      defaults.set(true, forKey: Extra.youTube.key)
      world.withLock { $0.said = [Said(id: "c1", text: "جميل", at: .now.addingTimeInterval(5))] }
      await step(.now)
      #expect(world.withLock(\.sent).count == 1)
    }
  }

  @Test func anOldSignInIsAskedForAgainAndNothingIsRead() async throws {
    try await with(scope: nil) { replies, world, _, step, defaults in
      defaults.set(true, forKey: Extra.youTube.key)
      await step(.now)
      #expect(replies.state == .needsSignIn && world.withLock(\.reads) == 0)
    }
  }

  @Test func stopsAtTheDaysLimitAndGoesOnLater() async throws {
    try await with { replies, world, _, step, defaults in
      defaults.set(true, forKey: Extra.youTube.key)
      let now = Date.now
      world.withLock { $0.said = (0..<60).map { Said(id: "c\($0)", author: "P\($0)", at: now.addingTimeInterval(Double($0 + 1))) } }
      await step(now)
      #expect(world.withLock(\.sent).count == 50)
      let reads = world.withLock(\.reads)
      await step(now.addingTimeInterval(120))
      #expect(world.withLock(\.sent).count == 50 && world.withLock(\.reads) == reads)
      await step(now.addingTimeInterval(86_500))
      #expect(world.withLock(\.sent).count == 60)
    }
  }

  @Test func whatWasNotSentIsTriedAgainAndWhatCannotBeIsNot() async throws {
    try await with { replies, world, _, step, defaults in
      defaults.set(true, forKey: Extra.youTube.key)
      let now = Date.now
      world.withLock { ($0.said, $0.refusal) = ([Said(id: "c1", at: now.addingTimeInterval(1))], .offline) }
      await step(now)
      #expect(replies.state == .offline)
      world.withLock { $0.refusal = .json(#"{"error": {"errors": [{"reason": "quotaExceeded"}]}}"#, 403) }
      await step(now.addingTimeInterval(120))
      #expect(replies.state == .resting)
      world.withLock { $0.refusal = nil }
      await step(now.addingTimeInterval(240))
      #expect(world.withLock(\.sent).isEmpty, "it waits an hour")
      await step(now.addingTimeInterval(4000))
      #expect(world.withLock(\.sent).count == 1)
      world.withLock { ($0.said, $0.refusal) = ([Said(id: "c9", author: "P9", at: now.addingTimeInterval(4100))], .json(#"{"error": {"errors": [{"reason": "operationNotSupported"}]}}"#, 400)) }
      await step(now.addingTimeInterval(4120))
      world.withLock { $0.refusal = nil }
      await step(now.addingTimeInterval(4240))
      #expect(world.withLock(\.sent).count == 1)
    }
  }
}

extension ReelStore {
  fileprivate func publishForTests(_ post: UUID, as id: String, account: String) throws {
    try database.run(
      "UPDATE posts SET status = 'published', external_id = ?, account = ? WHERE id = ?", [.text(id), .text(account), .text(post.uuidString)])
  }
}
