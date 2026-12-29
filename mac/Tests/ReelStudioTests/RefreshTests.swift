import Foundation
import ReelStudioCore
import Testing
import os

@testable import ReelStudio

/// The button that sends what was changed and brings what is new.
@MainActor @Suite struct RefreshTests {
  private final class Line: Sendable {
    let isOff = OSAllocatedUnfairLock(initialState: false)
    let isBroken = OSAllocatedUnfairLock(initialState: false)
    let people = OSAllocatedUnfairLock(initialState: 0)
  }

  private func withModel(_ body: (AppModel, ReelStore, FakeHTTP, Line) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    defer {
      try? FileManager.default.removeItem(at: directory)
      for name in SecretName.allCases { try? secrets.remove(name) }
    }
    let (line, rule) = (Line(), UUID())
    let fake = FakeHTTP { call, _ in
      if line.isOff.withLock({ $0 }) { return .offline }
      if line.isBroken.withLock({ $0 }) { return .json("", 500) }
      switch call.name {
      case let name where name.hasPrefix("GET /numbers"): return .json(#"{"ok": true, "account": "17", "days": [], "pageDays": [], "past": [], "numbers": [], "media": [], "more": false}"#)
      case "GET /status":
        let now = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        return .json(#"{"ok": true, "version": 1, "connected": true, "username": "creator", "lastCheck": "\#(now)", "lastEvent": "\#(now)", "badSignature": null, "lastReply": null, "problem": null, "reels": 1, "account": "17"}"#)
      case let name where name.hasPrefix("GET /log?after="):
        let (after, last) = (Int(name.split(separator: "=").last!)!, line.people.withLock { $0 })
        let rows = after < last ? (after + 1...last).map { #"{"id": \#($0), "reel": "\#(rule)", "username": "f\#($0)", "text": "", "result": "sent", "at": "\#(Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))"}"# } : []
        return .json(#"{"ok": true, "rows": [\#(rows.joined(separator: ","))]}"#)
      case "GET /client/v4/accounts?per_page=5": return .json(#"{"result": [{"id": "acc"}]}"#)
      case let name where name.hasPrefix("GET /client/v4/accounts/acc/d1"): return .json(#"{"result": [{"uuid": "db", "name": "reel-studio"}]}"#)
      case let name where name.contains("kv/namespaces"): return .json(#"{"result": [{"id": "kv", "title": "reel-studio"}]}"#)
      case "GET /client/v4/accounts/acc/workers/subdomain": return .json(#"{"result": {"subdomain": "mine"}}"#)
      default: return .json(#"{"ok": true, "reels": 1, "bad": [], "result": {}}"#)
      }
    }
    let library = try Library(directory: directory)
    try await library.store.save(ReplyRule(title: "قديم", keyword: "إضاءة", link: URL(string: "https://example.com/a")!, mediaIDs: ["179"]))
    let replies = Replies(secrets: secrets, http: fake.http, script: { Data("script".utf8) }, pause: {})
    try await replies.install(key: "cf-key", in: library.store)
    let model = AppModel(replies: replies, publisher: Publisher(replies: replies, secrets: secrets, http: fake.http)) { library }
    await model.load()
    try await body(model, library.store, fake, line)
  }

  @Test func sendsWhatIsTypedAndBringsWhoCame() async throws {
    try await withModel { model, store, fake, line in
      line.people.withLock { $0 = 5 }
      await model.refresh()  // those are old news from here on
      line.people.withLock { $0 = 7 }
      var texts = model.replies.texts
      texts.finalButton = "حمّل الدليل"
      model.replies.typed = texts
      model.replies.typedAuto = "نورت\nتسلم"
      #expect(model.hasUnsent)
      await model.refresh()
      #expect(!model.hasUnsent && !model.isRefreshing)
      let saved1 = try await store.setting(.replyTexts, as: ReplyTexts.self)
      #expect(saved1?.finalButton == "حمّل الدليل")
      let saved2 = try await store.setting(.autoReplies, as: AutoReplies.self)
      #expect(saved2?.commentReplies == ["نورت", "تسلم"])
      #expect(await fake.calls.last { $0.name == "PUT /rules" }?.body.contains("حمّل الدليل") == true)
      #expect(model.news?.isBad == false && model.news?.title == "تعديلك شغال من دلوقتي")
      #expect(model.news?.detail.contains("على شخصين جداد") == true)
      await model.refresh()
      #expect(model.news?.title == "كل حاجة متحدّثة" && model.news?.detail == "مفيش ردود جديدة.")
    }
  }

  /// Not half of it: a good text beside a bad link would go out while the note says nothing did.
  @Test func somethingWrongSendsNothingAndSaysWhat() async throws {
    try await withModel { model, store, fake, _ in
      let before = await fake.calls.count
      var texts = model.replies.texts
      texts.finalButton = "حمّل الدليل"
      model.replies.typed = texts
      model.replies.typedLink = ("مش لينك", model.replies.rules[0].id)
      await model.refresh()
      #expect(model.news?.isBad == true && model.news?.detail == Failure.badLink)
      #expect(model.hasUnsent && model.replies.typed == texts)
      let saved3 = try await store.setting(.replyTexts, as: ReplyTexts.self)
      #expect(saved3 == nil)
      #expect(await fake.calls.count == before)
      model.replies.typedLink = nil
      model.replies.typed?.finalButton = " "
      await model.refresh()
      #expect(model.news?.detail == model.replies.typed?.problems.first?.text)
    }
  }

  @Test func withoutInternetTheChangeIsKeptAndStillCalledUnsent() async throws {
    try await withModel { model, store, _, line in
      line.isOff.withLock { $0 = true }
      var texts = model.replies.texts
      texts.finalButton = "حمّل الدليل"
      model.replies.typed = texts
      await model.refresh()
      #expect(model.news?.isBad == true && model.news?.title == "مفيش اتصال دلوقتي")
      #expect(model.replies.typed == nil && model.hasUnsent)
      let saved4 = try await store.setting(.replyTexts, as: ReplyTexts.self)
      #expect(saved4?.finalButton == "حمّل الدليل")
      line.isOff.withLock { $0 = false }
      await model.refresh()
      #expect(!model.hasUnsent && model.news?.title == "تعديلك وصل لخدمتك")
    }
  }

  /// The switch may be off, so nobody gets it yet.
  @Test func onlyAMessageIsCalledWorking() async throws {
    try await withModel { model, _, _, _ in
      model.replies.typedAuto = "نورت"
      await model.refresh()
      #expect(model.news?.isBad == false && model.news?.title == "تعديلك وصل لخدمتك")
    }
  }

  @Test func whatTheMinuteBroughtIsStillCounted() async throws {
    try await withModel { model, store, _, line in
      line.people.withLock { $0 = 2 }
      await model.replies.refresh(in: store)
      await model.refresh()
      #expect(model.news?.detail.contains("على شخصين جداد") == true)
    }
  }

  @Test func anErrorAtTheServiceKeepsTheMark() async throws {
    try await withModel { model, _, _, line in
      line.isBroken.withLock { $0 = true }
      var texts = model.replies.texts
      texts.finalButton = "حمّل الدليل"
      model.replies.typed = texts
      await model.refresh()
      #expect(model.hasUnsent && model.news?.isBad == true && model.news?.detail.hasPrefix("تعديلك محفوظ على الجهاز.") == true)
    }
  }

  @Test func aBadLinkOnAReelIsNotCalledDone() async throws {
    try await withModel { model, store, _, _ in
      let reel = Reel(title: "ريل", videoPath: "none.mp4")
      let entry = try await store.save(ReelDraft(reel: reel, platforms: [.instagram], scheduledAt: nil), at: .now)
      await model.load()
      await model.show(.reel(reel.id))
      let editor = model.editor(for: entry, in: try #require(model.library))
      model.leave = { await editor.finish() }
      editor.linkText = "مش لينك"
      await model.refresh()
      #expect(model.news?.isBad == true && model.news?.detail == Failure.badLink)
    }
  }

  @Test func aPageThatCannotSaveStopsIt() async throws {
    try await withModel { model, _, fake, _ in
      let before = await fake.calls.count
      model.leave = { false }
      await model.refresh()
      #expect(model.news?.isBad == true && model.leave != nil)
      #expect(await fake.calls.count == before)
    }
  }

  @Test func theAccountsAreLookedAtBeforeItSaysDone() async throws {
    try await withModel { model, _, _, _ in
      #expect(model.publisher.connected.isEmpty)
      await model.refresh()
      #expect(model.publisher.connected[.instagram] == "17")
    }
  }

  @Test(arguments: [(0, "مفيش ردود جديدة."), (1, "خدمتك ردت على شخص جديد."), (2, "خدمتك ردت على شخصين جداد."), (7, "خدمتك ردت على 7 أشخاص جداد."), (12, "خدمتك ردت على 12 شخص جديد.")])
  func countsInArabic(count: Int, words: String) { #expect(News.replies(count) == words) }
}

@MainActor @Suite struct YouTubeTitleTests {
  @Test func manyAreApprovedWithTheTitlesThatWereTyped() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = try Library(directory: directory)
    let model = AppModel { library }
    let reel = Reel(title: "IMG_1", videoPath: "none.mp4")
    let seen = try await library.store.save(ReelDraft(reel: reel, platforms: [.youtube], scheduledAt: .now.addingTimeInterval(3600)), at: .now)
    await model.load()
    // There is no video, so it is not approved. The title that was typed is kept, and the reason names the reel by it.
    let left = await model.approveAll([seen], titles: [reel.id: "3 أخطاء"])
    #expect(left.count == 1 && left[0].contains("«3 أخطاء»"))
    #expect(model.reels.map(\.title) == ["3 أخطاء"] && model.entries[0].status != .scheduled)
  }

  @Test func eachWrongTitleHasItsReason() {
    #expect(YouTubeTitle.Problem.allCases.allSatisfy { !$0.text.isEmpty })
    #expect(Set(YouTubeTitle.Problem.allCases.map(\.text)).count == YouTubeTitle.Problem.allCases.count)
  }
}
