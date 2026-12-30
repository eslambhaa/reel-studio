import Foundation
import ReelStudioCore
import Testing
import os

@testable import ReelStudio

/// The customer's service, as far as the app can tell.
private func service(
  connected: Bool = true, problem: String = "null", lastCheck: Date = .now,
  event: String = #""2026-12-27T12:00:00.000Z""#, badSignature: String = "null",
  _ change: @escaping @Sendable (FakeHTTP.Call, Int) -> FakeHTTP.Answer? = { _, _ in nil }
) -> FakeHTTP {
  let time = lastCheck.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
  return FakeHTTP { call, count in
    if let answer = change(call, count) { return answer }
    switch call.name {
    case "GET /status":
      return .json(
        #"{"ok": true, "version": 1, "connected": \#(connected), "username": "creator", "lastCheck": "\#(time)", "lastEvent": \#(event), "badSignature": \#(badSignature), "lastReply": null, "problem": \#(problem), "reels": 1}"#
      )
    case "PUT /connection": return .json(#"{"ok": true, "username": "creator", "live": true}"#)
    case let name where name.hasPrefix("GET /log"): return .json(#"{"ok": true, "rows": []}"#)
    case "GET /client/v4/accounts?per_page=5": return .json(#"{"result": [{"id": "acc"}]}"#)
    case let name where name.hasPrefix("GET /client/v4/accounts/acc/d1"):
      return .json(#"{"result": [{"uuid": "db", "name": "reel-studio"}]}"#)
    case let name where name.contains("kv/namespaces"): return .json(#"{"result": [{"id": "kv", "title": "reel-studio"}]}"#)
    case "GET /client/v4/accounts/acc/workers/subdomain": return .json(#"{"result": {"subdomain": "mine"}}"#)
    default: return .json(#"{"ok": true, "reels": 1, "bad": [], "result": {}}"#)
    }
  }
}

@MainActor private func withReplies(
  _ fake: FakeHTTP, installed: Bool = true, http: HTTP? = nil, script: String = "script", defaults: UserDefaults = .standard, _ body: (Replies, ReelStore, SecretStore) async throws -> Void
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
  let replies = Replies(secrets: secrets, http: http ?? fake.http, defaults: defaults, script: { Data(script.utf8) }, pause: {})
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
      #expect(replies.state.isConnected)
      try await replies.turn(false, [replies.rules[0]], in: store)
      await replies.settle()
      #expect(replies.rules.map(\.isOn) == [false])
      #expect(await fake.count("PUT /rules") == 2)
      try await replies.remove([replies.rules[0]], in: store)
      await replies.settle()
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
      #expect(replies.state.isConnected)
    }
  }

  @Test func aServiceThatLostItsWordsGetsThemAgain() async throws {
    let fake = service { call, count in
      call.name == "GET /status" && count == 4
        ? .json(#"{"ok": true, "version": 1, "connected": true, "username": "c", "lastEvent": "2026-12-27T12:00:00.000Z", "reels": 0}"#) : nil
    }
    try await withReplies(fake) { replies, store, _ in
      for _ in 0..<3 { await replies.refresh(in: store) }
      #expect(await fake.count("PUT /rules") == 2)
    }
  }

  /// Only when the user asks for it, only once it has worked, and gone when Cloudflare does not know it any more.
  @Test func theCloudflareKeyIsKeptOnlyWhenAskedFor() async throws {
    let suite = "reelstudio-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.discard(suite) }
    let isDeleted = OSAllocatedUnfairLock(initialState: false)
    let fake = service { call, _ in
      call.name.hasPrefix("GET /client/v4/accounts?") && isDeleted.withLock(\.self) ? .json(#"{"errors": [{"code": 1000}]}"#, 401) : nil
    }
    try await withReplies(fake, defaults: defaults) { replies, store, secrets in
      #expect(try secrets.get(.cloudflare) == nil && !replies.keepsCloudflareKey)
      isDeleted.withLock { $0 = true }
      await #expect(throws: InstallError.self) { try await replies.install(key: "bad", keeping: true, in: store) }
      #expect(try secrets.get(.cloudflare) == nil, "it did not work")
      isDeleted.withLock { $0 = false }
      try await replies.install(key: " cf-kept ", keeping: true, in: store)
      #expect(try secrets.get(.cloudflare) == "cf-kept" && replies.keepsCloudflareKey)
      let before = await fake.calls.count
      try await replies.update(in: store)
      #expect(await fake.calls.dropFirst(before).contains { $0.headers["Authorization"] == "Bearer cf-kept" })
      #expect(await !fake.calls.contains { $0.body.contains("cf-kept") }, "the service itself never gets it")
      isDeleted.withLock { $0 = true }
      await #expect(throws: InstallError.badKey) { try await replies.update(in: store) }
      #expect(try secrets.get(.cloudflare) == nil && !replies.keepsCloudflareKey, "asked for again")
      isDeleted.withLock { $0 = false }
      try await replies.install(key: "cf-kept", keeping: true, in: store)
      try replies.forgetCloudflareKey()
      #expect(try secrets.get(.cloudflare) == nil && !defaults.bool(forKey: "keepsCloudflareKey"))
    }
  }

  /// It has the channel's key exactly while the user wants it to.
  @Test func theServiceAnswersOnYouTubeOnlyWhileItIsTurnedOn() async throws {
    let suite = "reelstudio-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.discard(suite) }
    let has = OSAllocatedUnfairLock<(key: String, state: String)?>(initialState: nil), version = OSAllocatedUnfairLock(initialState: 7)
    let fake = service { call, _ in
      switch call.name {
      case "GET /status":
        let youtube = has.withLock { $0.map { #"{"key": "\#($0.key)", "state": "\#($0.state)"}"# } ?? "null" }
        return .json(#"{"ok": true, "version": \#(version.withLock(\.self)), "connected": true, "username": "c", "lastEvent": "2026-12-27T12:00:00.000Z", "reels": 1, "youtube": \#(youtube)}"#)
      case "PUT /youtube":
        has.withLock { $0 = (call.body.firstMatch(of: /"key":"(\w+)"/).map { String($0.1) } ?? "", "on") }
        return .json(#"{"ok": true}"#)
      case "DELETE /youtube":
        has.withLock { $0 = nil }
        return .json(#"{"ok": true}"#)
      default: return nil
      }
    }
    try await withReplies(fake, defaults: defaults) { replies, store, secrets in
      func connect(_ refresh: String, scope: String?) throws {
        var keys = YouTubeKeys(clientID: "c", clientSecret: "s", refreshToken: refresh, channel: "ق", channelID: "UC1")
        keys.scope = scope
        try secrets.set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .youtube)
      }
      let scope = "https://www.googleapis.com/auth/youtube.force-ssl"
      try connect("r1", scope: scope)
      #expect(replies.youTube == .off && has.withLock { $0 == nil })
      defaults.set(true, forKey: Extra.youTube.key)
      await replies.refresh(in: store)
      #expect(replies.youTube == .needsService && has.withLock { $0 == nil })
      version.withLock { $0 = 8 }
      try connect("r1", scope: nil)
      await replies.refresh(in: store)
      #expect(replies.youTube == .needsSignIn && has.withLock { $0 == nil })
      try connect("r1", scope: scope)
      await replies.refresh(in: store)
      await replies.refresh(in: store)
      #expect(replies.youTube == .on)
      #expect(await fake.count("PUT /youtube") == 1)
      has.withLock { $0?.state = "expired" }
      await replies.refresh(in: store)
      #expect(replies.youTube == .needsSignIn)
      try connect("r2", scope: scope)
      await replies.refresh(in: store)
      #expect(replies.youTube == .on)
      #expect(await fake.count("PUT /youtube") == 2)
      defaults.set(false, forKey: Extra.youTube.key)
      await replies.refresh(in: store)
      #expect(replies.youTube == .off && has.withLock { $0 == nil })
    }
  }

  @Test func thePageIsAnsweredOnlyWhileItIsTurnedOn() async throws {
    let suite = "reelstudio-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.discard(suite) }
    struct Page: Sendable { var version = 10, name = "null", replies = "null", refuses = true }
    let page = OSAllocatedUnfairLock(initialState: Page())
    let fake = service { call, _ in
      page.withLock { page in
        switch call.name {
        case "GET /status":
          return .json(#"{"ok": true, "version": \#(page.version), "connected": true, "username": "c", "lastEvent": "2026-12-27T12:00:00.000Z", "reels": 1, "facebook": \#(page.name), "pageReplies": \#(page.replies)}"#)
        case "PUT /page-replies":
          if page.refuses { return .json(#"{"ok": false, "error": "permission"}"#, 400) }
          page.replies = #"{"heard": null, "problem": null}"#
          return .json(#"{"ok": true}"#)
        case "DELETE /page-replies":
          page.replies = "null"
          return .json(#"{"ok": true}"#)
        default: return nil
        }
      }
    }
    try await withReplies(fake, defaults: defaults) { replies, store, _ in
      @MainActor func state(_ change: @Sendable (inout Page) -> Void = { _ in }) async -> Replies.FacebookState {
        page.withLock { change(&$0) }
        await replies.refresh(in: store)
        return replies.facebook
      }
      #expect(await state() == .off)
      defaults.set(true, forKey: Extra.facebook.key)
      #expect(await state() == .needsService)
      #expect(await state { $0.version = 11 } == .needsPage)
      #expect(await state { $0.name = "\"ص\"" } == .needsPermission)
      #expect(await state { $0.refuses = false } == .unheard)
      #expect(await state() == .unheard)
      #expect(await state { $0.replies = #"{"heard": "2026-12-28T12:00:00.000Z", "problem": null}"# } == .on)
      #expect(await state { $0.replies = #"{"heard": "2026-12-28T12:00:00.000Z", "problem": "messages"}"# } == .needsMessages)
      defaults.set(false, forKey: Extra.facebook.key)
      #expect(await state() == .off)
      #expect(page.withLock(\.replies) == "null")
    }
  }

  @Test func saysWhyItStopped() async throws {
    for (problem, lastCheck, why): (String, Date, Replies.Stop) in [
      (#""expired""#, .now, .expired), (#""unreachable""#, .now, .instagram), (#""permission""#, .now, .permission),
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
      #expect(replies.state == .unknown(isBehind: false))
      // The switch is off here, and the service has not heard.
      try await replies.turn(false, [replies.rules[0]], in: store)
      await replies.settle()
      #expect(replies.state == .unknown(isBehind: true))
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
      await #expect(throws: StoreError.self) { try await replies.save(texts, in: store) }
      texts.final = "الملف أهو"
      try await replies.save(texts, in: store)
      await replies.settle()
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

  /// The button in the message reaches the service only through Instagram's own signals.
  @Test func notCalledWorkingUntilInstagramHasSpoken() async throws {
    try await withReplies(service(event: "null")) { replies, _, _ in #expect(replies.state == .unconfirmed(isSubscribed: true)) }
    let bad = service(event: "null", badSignature: #""2026-12-27T12:00:00.000Z""#)
    try await withReplies(bad) { replies, _, _ in #expect(replies.state == .stopped(.wrongSecret)) }
  }

  @Test func aRefusedRuleIsMarkedAndTheRestWork() async throws {
    let refused = OSAllocatedUnfairLock(initialState: "")
    let fake = service { call, _ in
      if call.name == "PUT /rules" { return .json(#"{"ok": true, "reels": 0, "bad": ["\#(refused.withLock(\.self))"]}"#) }
      return call.name == "GET /status"
        ? .json(#"{"version": 1, "connected": true, "lastEvent": "2026-12-27T12:00:00.000Z", "reels": 0}"#) : nil
    }
    try await withReplies(fake, installed: false) { replies, store, _ in
      let id = try #require(try await store.replyRules().first?.id)
      refused.withLock { $0 = id.uuidString }
      try await replies.install(key: "k", in: store)
      await replies.refresh(in: store)
      #expect(replies.refused == [id] && replies.state.isConnected)
      #expect(await fake.count("PUT /rules") == 1, "asked once, not every minute")
    }
  }

  @Test func aServiceThatRefusesTheListStillSendsItsLog() async throws {
    let fake = service { call, _ in call.name == "PUT /rules" ? .json(#"{"ok": false, "error": "texts"}"#, 400) : nil }
    try await withReplies(fake) { replies, _, _ in
      #expect(replies.state == .stopped(.notUpdated))
      #expect(await fake.count("GET /log?after=0") > 0)
    }
  }

  /// Sending "no words" because the file could not be read would stop every reply.
  @Test func anUnreadableFileSendsNothing() async throws {
    let fake = service()
    try await withReplies(fake) { replies, store, _ in
      let before = await fake.count("PUT /rules")
      try await store.breakForTests("DROP TABLE old_posts")
      await replies.refresh(in: store)
      #expect(await fake.count("PUT /rules") == before)
      #expect(replies.rules.count == 1)
    }
  }

  @Test func savingAFormTwiceIsOneRule() async throws {
    try await withReplies(service()) { replies, store, _ in
      var form = RuleForm()
      (form.post, form.keyword, form.link) = (("180", "ر"), "خطة", "example.com/b")
      for _ in 0..<2 { try await replies.save(try #require(form.rule), in: store) }
      #expect(replies.rules.count == 2)  // this one, and the one that was there
    }
  }

  @Test func savingDoesNotWaitForTheInternet() async throws {
    let gate = AsyncStream<Void>.makeStream()
    let isSlow = OSAllocatedUnfairLock(initialState: false)
    let fake = service()
    let slow: HTTP = { request in
      if isSlow.withLock(\.self) { for await _ in gate.stream { break } }
      return try await fake.http(request)
    }
    try await withReplies(fake, http: slow) { replies, store, _ in
      isSlow.withLock { $0 = true }
      var texts = replies.texts
      texts.final = "الملف أهو"
      replies.typed = texts
      try await replies.save(texts, in: store)
      #expect(replies.texts.final == "الملف أهو" && replies.typed == nil)
      isSlow.withLock { $0 = false }
      gate.continuation.finish()
      await replies.settle()
    }
  }

  @Test func brokenKeysAreSaidAndReplaced() async throws {
    try await withReplies(service()) { replies, store, secrets in
      try secrets.set("not keys", for: .replySync)
      await replies.refresh(in: store)
      #expect(replies.state == .stopped(.keys))
      try await replies.install(key: "k", in: store)
      #expect(replies.state.isConnected)
    }
  }

  @Test func aNewerServiceInTheAppIsOffered() async throws {
    #expect(Replies.version(of: Data("// x\nconst VERSION = 12;\n".utf8)) == 12)
    let real = try Data(
      contentsOf: resourcesDirectory.appending(path: "../../../../worker/worker.js").standardizedFileURL)
    #expect(Replies.version(of: real) != nil)
    try await withReplies(service(), script: "const VERSION = 2;") { replies, _, _ in #expect(replies.hasNewerService) }
    try await withReplies(service(), script: "const VERSION = 1;") { replies, _, _ in #expect(!replies.hasNewerService) }
  }

  @Test func aPersonIsForgottenEverywhere() async throws {
    let fake = service()
    try await withReplies(fake) { replies, store, _ in
      try await store.add([
        ReplyLogEntry(id: 1, ruleID: UUID(), username: "fan", comment: "x", result: .sent, at: .now),
        ReplyLogEntry(id: 2, ruleID: UUID(), username: "other", comment: "x", result: .sent, at: .now),
      ])
      try await replies.forget("fan", in: store)
      #expect(replies.log.map(\.username) == ["other"])
      #expect(await fake.count("DELETE /person?username=fan") == 1)
    }
  }

  @Test func askingToFollowIsTurnedOffForEveryReelAndBackAsItWas() async throws {
    let fake = service()
    try await withReplies(fake) { replies, store, _ in
      func last() async -> String { await fake.calls.last { $0.name == "PUT /rules" }?.body ?? "" }
      #expect(replies.asksToFollow)
      #expect(await last().contains(#""followersOnly":true"#))
      try await replies.askToFollow(false, in: store)
      await replies.settle()
      #expect(!replies.asksToFollow)
      #expect(await last().contains(#""followersOnly":false"#))
      #expect(replies.rules[0].followersOnly, "what was chosen for the reel is kept")
      try await replies.askToFollow(true, in: store)
      await replies.settle()
      #expect(await last().contains(#""followersOnly":true"#))
    }
  }

  /// One line on the page can be a reel on Instagram and the same one on YouTube.
  @Test func aFormSavesEveryRuleItWasOpenedFrom() async throws {
    try await withReplies(service()) { replies, store, _ in
      let link = URL(string: "https://example.com/a")!
      let (post, video) = (ReplyRule(title: "قديم", keyword: "كلمة", link: link, mediaIDs: ["555"]), ReplyRule(title: "قديم", keyword: "كلمة", link: link, mediaIDs: [], videoIDs: ["v"]))
      for rule in [post, video] { try await replies.save(rule, in: store) }
      var form = RuleForm([post, video])
      (form.keyword, form.link, form.answers) = ("جديدة", "example.com/b", .similar)
      try await store.setReplies(false, for: video.id)  // turned meanwhile, and not read again yet
      try await replies.save(form, in: store)
      let saved = replies.rules.filter { [post.id, video.id].contains($0.id) }
      #expect(saved.count == 2 && saved.allSatisfy { $0.keyword == "جديدة" && $0.answers == .similar && $0.link.absoluteString == "https://example.com/b" })
      #expect(saved.first { $0.id == video.id }?.isOn == false && saved.first { $0.id == post.id }?.isOn == true)
      form.link = "مش رابط"
      await #expect(throws: (any Error).self) { try await replies.save(form, in: store) }
      try await replies.turn(false, [post, video], in: store)
      #expect(replies.rules.filter(\.isOn).allSatisfy { ![post.id, video.id].contains($0.id) })
      try await replies.remove([post, video], in: store)
      #expect(replies.rules.count == 1)
    }
  }

  @Test func aReplyClosesOnlyItselfWhenItIsSaved() async throws {
    try await withReplies(service()) { replies, store, _ in
      let post = ReplyRule(title: "قديم", keyword: "كلمة", link: URL(string: "https://example.com/a")!, mediaIDs: ["555"])
      try await replies.save(post, in: store)
      @MainActor func open() { replies.form = RuleForm(post); replies.form?.link = "example.com/b" }
      open()
      let saving = Task { try await replies.saveOpenForm(in: store) }
      await Task.yield()
      #expect(replies.isSavingForm, "its page is closed to typing")
      let other = RuleForm(forNewest: true)
      replies.form = other  // from the home page, meanwhile
      try await saving.value
      #expect(replies.form?.id == other.id && !replies.isSavingForm)
      open()
      try await replies.saveOpenForm(in: store)
      #expect(replies.form == nil && replies.rules.contains { $0.link.absoluteString == "https://example.com/b" })
      replies.form = RuleForm(post)
      replies.form?.link = "مش رابط"
      await #expect(throws: (any Error).self) { try await replies.saveOpenForm(in: store) }
      #expect(replies.form != nil && !replies.isSavingForm, "it can be put right")
    }
  }

  @Test func whatIsTypedDuringASaveIsKept() async throws {
    try await withReplies(service()) { replies, store, _ in
      var (first, second) = (ReplyTexts(), ReplyTexts())
      (first.final, second.final) = ("أول", "تاني")
      replies.typed = first
      let savingTexts = Task { try await replies.save(first, in: store) }
      await Task.yield()
      replies.typed = second
      try await savingTexts.value
      #expect(replies.texts == first && replies.typed == second)
    }
  }

  /// The button, Meta's page, and back.
  @Test func theButtonOpensMetaAndWaitsForTheYes() async throws {
    let fake = service { call, count in
      switch call.name {
      case "PUT /login": .json(#"{"ok": true, "url": "https://www.facebook.com/dialog/oauth?state=x"}"#)
      case "GET /login": .json(#"{"ok": true, "state": "\#(count < 3 ? "waiting" : "done")", "name": "creator", "error": null, "choices": []}"#)
      default: nil
      }
    }
    try await withReplies(fake) { replies, store, secrets in
      let model = AppModel(replies: replies, publisher: Publisher(replies: replies, secrets: secrets, http: fake.http)) { throw CancellationError() }
      var opened: [URL] = [], isDone = false
      let login = MetaLogin(open: { opened.append($0) }, pause: {})
      login.secrets[.instagram] = "s"
      login.start(.instagram, app: MetaApp(appId: "11", appSecret: "s", configId: "22"), model, store) { isDone = true }
      #expect(login.waiting == .instagram)
      await login.settle()
      #expect(opened.map { $0.host() } == ["www.facebook.com"] && isDone && login.waiting == nil && login.failure == nil)
      #expect(login.secrets[.instagram] == nil, "the service has it now")
    }
  }

  @Test func theUserChoosesOnePageOrHearsWhyNot() async throws {
    let isNo = OSAllocatedUnfairLock(initialState: false)
    let fake = service { call, _ in
      switch call.name {
      case "PUT /login": .json(#"{"ok": true, "url": "https://www.facebook.com/x"}"#)
      case "GET /login" where isNo.withLock { $0 }: .json(#"{"ok": true, "state": "failed", "name": null, "error": "cancelled", "choices": []}"#)
      case "GET /login": .json(#"{"ok": true, "state": "choose", "name": null, "error": null, "choices": [{"id": "900", "name": "أ"}, {"id": "901", "name": "ب"}]}"#)
      default: nil
      }
    }
    try await withReplies(fake) { replies, store, secrets in
      let model = AppModel(replies: replies, publisher: Publisher(replies: replies, secrets: secrets, http: fake.http)) { throw CancellationError() }
      let login = MetaLogin(open: { _ in }, pause: {})
      login.start(.facebook, app: nil, model, store)
      await login.settle()
      #expect(login.waiting == .facebook && login.choices.map(\.id) == ["900", "901"])
      login.choose(login.choices[1], model, store)
      await login.settle()
      #expect(await fake.calls.last { $0.name == "PUT /login-choice" }?.body == #"{"id":"901"}"#)
      #expect(login.waiting == nil && login.choices.isEmpty)
      isNo.withLock { $0 = true }
      login.start(.facebook, app: nil, model, store)
      await login.settle()
      #expect(login.failure?.place == .facebook && login.waiting == nil)
    }
  }
}
