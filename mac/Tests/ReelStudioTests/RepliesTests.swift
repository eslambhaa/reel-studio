import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

/// The customer's service, as far as the app can tell.
private func service(
  connected: Bool = true, problem: String = "null", lastCheck: Date = .now,
  _ change: @escaping @Sendable (FakeHTTP.Call, Int) -> FakeHTTP.Answer? = { _, _ in nil }
) -> FakeHTTP {
  let time = lastCheck.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  return FakeHTTP { call, count in
    if let answer = change(call, count) { return answer }
    switch call.name {
    case "GET /status":
      return .json(
        #"{"ok": true, "version": 1, "connected": \#(connected), "username": "creator", "lastCheck": "\#(time)", "lastReply": null, "problem": \#(problem), "reels": 1}"#
      )
    case "PUT /connection": return .json(#"{"ok": true, "username": "creator", "live": true}"#)
    case let name where name.hasPrefix("GET /log"): return .json(#"{"ok": true, "rows": []}"#)
    case "GET /client/v4/accounts?per_page=5": return .json(#"{"result": [{"id": "acc"}]}"#)
    case let name where name.hasPrefix("GET /client/v4/accounts/acc/d1"):
      return .json(#"{"result": [{"uuid": "db", "name": "reel-studio"}]}"#)
    case "GET /client/v4/accounts/acc/workers/subdomain": return .json(#"{"result": {"subdomain": "mine"}}"#)
    default: return .json(#"{"ok": true, "reels": 1, "result": {}}"#)
    }
  }
}

@MainActor private func withReplies(
  _ fake: FakeHTTP, installed: Bool = true, _ body: (Replies, ReelStore, SecretStore) async throws -> Void
) async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
  let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
  defer {
    try? FileManager.default.removeItem(at: directory)
    for name in SecretName.allCases { try? secrets.remove(name) }
  }
  let store = try ReelStore(directory: directory)
  let rule = ReplyRule(title: "قديم", keyword: "إضاءة", link: URL(string: "https://example.com/a")!, mediaIDs: ["179"])
  try await store.save(rule)
  let replies = Replies(secrets: secrets, http: fake.http, script: { Data("script".utf8) }, pause: {})
  if installed { try await replies.install(key: "cf-key", in: store) }
  try await body(replies, store, secrets)
}

extension FakeHTTP {
  fileprivate func count(_ name: String) -> Int { calls.count { $0.name == name } }
}

@MainActor @Suite struct RepliesTests {
  @Test func nothingIsAskedBeforeInstalling() async throws {
    let fake = service()
    try await withReplies(fake, installed: false) { replies, store, _ in
      await replies.refresh(in: store)
      #expect(replies.state == .notInstalled)
      #expect(replies.rules.map(\.keyword) == ["إضاءة"])
      #expect(await fake.calls.isEmpty)
    }
  }

  @Test func installingKeepsOurKeysAndForgetsCloudflares() async throws {
    let fake = service(connected: false)
    try await withReplies(fake) { replies, store, secrets in
      #expect(replies.state == .notConnected)
      let kept = try #require(try secrets.get(.replySync))
      #expect(try secrets.get(.cloudflare) == nil)
      #expect(!kept.contains("cf-key"))
      #expect(try await store.setting(.serviceAddress, as: URL.self)?.host() == "reel-studio.mine.workers.dev")
      // The same keys the next time, or the service could not read the account it is connected to.
      try await replies.install(key: "cf-key-2", in: store)
      #expect(try secrets.get(.replySync) == kept)
    }
  }

  @Test func aStoppedInstallKeepsTheKeysForTheNextTry() async throws {
    let fake = service { call, count in
      call.path.hasSuffix("scripts/reel-studio") && count == 1 ? .json("{}", 403) : nil
    }
    try await withReplies(fake, installed: false) { replies, store, secrets in
      await replies.refresh(in: store)
      await #expect(throws: InstallError.missingPermission) { try await replies.install(key: "k", in: store) }
      #expect(replies.state == .notInstalled)
      let first = try secrets.get(.replySync)
      try await replies.install(key: "k", in: store)
      #expect(first != nil)
      #expect(try secrets.get(.replySync) == first)
    }
  }

  @Test func theSameWordsAreSentOnce() async throws {
    let fake = service()
    try await withReplies(fake) { replies, store, _ in
      await replies.refresh(in: store)
      await replies.refresh(in: store)
      #expect(await fake.count("PUT /rules") == 1)
      #expect(replies.state.isWorking)
      try await replies.turn(false, replies.rules[0], in: store)
      #expect(replies.rules.map(\.isOn) == [false])
      #expect(await fake.count("PUT /rules") == 2)
      try await replies.remove(replies.rules[0], in: store)
      #expect(await fake.calls.last { $0.name == "PUT /rules" }?.body.contains(#""reels":[]"#) == true)
    }
  }

  @Test func wordsThatDidNotArriveAreSentAgainAndNeverCalledWorking() async throws {
    let fake = service { call, count in call.name == "PUT /rules" && count <= 2 ? .json("", 502) : nil }
    try await withReplies(fake) { replies, store, _ in
      #expect(replies.state == .stopped(.notUpdated))
      await replies.refresh(in: store)
      #expect(replies.state == .stopped(.notUpdated))
      await replies.refresh(in: store)
      #expect(replies.state.isWorking)
    }
  }

  @Test func aServiceThatLostItsWordsGetsThemAgain() async throws {
    let fake = service { call, count in
      call.name == "GET /status" && count == 4
        ? .json(#"{"ok": true, "version": 1, "connected": true, "username": "c", "reels": 0}"#) : nil
    }
    try await withReplies(fake) { replies, store, _ in
      for _ in 0..<3 { await replies.refresh(in: store) }
      #expect(await fake.count("PUT /rules") == 2)
    }
  }

  @Test func saysWhyItStopped() async throws {
    for (problem, lastCheck, why): (String, Date, Replies.Stop) in [
      (#""expired""#, .now, .expired), (#""unreachable""#, .now, .instagram),
      ("null", .now.addingTimeInterval(-45 * 60), .silent),
    ] {
      try await withReplies(service(problem: problem, lastCheck: lastCheck)) { replies, _, _ in
        #expect(replies.state == .stopped(why))
      }
    }
  }

  /// The replies go on by themselves while this Mac has no internet, so it is not "stopped".
  @Test func noInternetIsNotAStop() async throws {
    let fake = service { call, count in call.name == "GET /status" && count > 2 ? .offline : nil }
    try await withReplies(fake) { replies, store, _ in
      await replies.refresh(in: store)
      #expect(replies.state == .unknown)
    }
  }

  @Test func theLogComesInPagesAndIsNotDoubled() async throws {
    let rule = UUID()
    @Sendable func rows(_ ids: ClosedRange<Int>) -> String {
      ids.map {
        #"{"id": \#($0), "reel": "\#(rule)", "username": "f", "text": "", "result": "sent", "at": "2026-12-27T12:00:00.000Z"}"#
      }.joined(separator: ",")
    }
    let fake = service { call, _ in
      switch call.path {
      case "/log?after=0": .json(#"{"ok": true, "rows": [\#(rows(1...200))]}"#)
      case "/log?after=200": .json(#"{"ok": true, "rows": [\#(rows(201...203))]}"#)
      default: nil
      }
    }
    try await withReplies(fake) { replies, store, _ in
      await replies.refresh(in: store)
      #expect(replies.log.first?.id == 203)
      let copied = try await store.replyLog(limit: 999)
      #expect(copied.count == 203)
      #expect(await fake.calls.last?.path == "/log?after=203")
    }
  }

  @Test func textsWithAProblemAreNotSaved() async throws {
    let fake = service()
    try await withReplies(fake) { replies, store, _ in
      var texts = replies.texts
      texts.final = ""
      #expect(await replies.save(texts, in: store) == false)
      texts.final = "الملف أهو"
      #expect(await replies.save(texts, in: store))
      #expect(replies.texts.final == "الملف أهو")
      #expect(await fake.calls.last { $0.name == "PUT /rules" }?.body.contains("الملف أهو") == true)
    }
  }

  @Test func givesMetaWhatItAsksFor() async throws {
    try await withReplies(service()) { replies, store, secrets in
      let given = try #require(replies.forMeta)
      #expect(given.webhook == "https://reel-studio.mine.workers.dev/webhook")
      #expect(given.privacy == "https://reel-studio.mine.workers.dev/privacy")
      #expect(given.word.count == 64)
    }
  }
}
