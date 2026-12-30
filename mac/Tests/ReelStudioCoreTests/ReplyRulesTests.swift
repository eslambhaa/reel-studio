import Foundation
import Testing

@testable import ReelStudioCore

private struct Shared: Decodable {
  struct Link: Decodable {
    let text: String
    let link: String?
  }
  let links: [Link]
  let longestLink: Int, longestKeyword: Int, mostPublicReplies: Int
  let texts: [String: Int]
  let rules: RulesPayload

  static func read() throws -> Shared {
    try JSONDecoder().decode(Shared.self, from: Data(contentsOf: repoRoot.appending(path: "shared/cases/replies.json")))
  }
}

private func rule(
  _ keyword: String = "إضاءة", link: String = "https://example.com/a", isOn: Bool = true, media: [String] = ["179"]
) -> ReplyRule {
  ReplyRule(
    id: UUID(), title: "ريل", keyword: keyword, link: URL(string: link)!, followersOnly: true, isOn: isOn,
    since: Date(timeIntervalSince1970: 1_800_000_000.25), mediaIDs: media)
}

@Suite struct ReplyRulesTests {
  @Test func linksAndLimitsAreTheServices() throws {
    let shared = try Shared.read()
    for item in shared.links { #expect(ReplyLink.parse(item.text)?.absoluteString == item.link, "\(item.text)") }
    let start = "https://example.com/"
    #expect(ReplyLink.parse(start + String(repeating: "a", count: shared.longestLink - start.count)) != nil)
    #expect(ReplyLink.parse(start + String(repeating: "a", count: shared.longestLink - start.count + 1)) == nil)
    #expect(ReplyRule.longestKeyword == shared.longestKeyword)
    #expect(ReplyTexts.mostPublicReplies == shared.mostPublicReplies)
    #expect(Dictionary(uniqueKeysWithValues: ReplyTexts.Part.allCases.map { ($0.rawValue, $0.longest) }) == shared.texts)
  }

  @Test func readsAndWritesTheSharedRules() throws {
    let rules = try Shared.read().rules
    #expect(rules.texts == ReplyTexts())
    let again = try JSONDecoder().decode(RulesPayload.self, from: JSONEncoder().encode(rules))
    #expect(again == rules)
    #expect(rules.reels.map(\.on) == [true, false])
  }

  @Test func aRuleBecomesWhatTheServiceTakes() throws {
    let payload = RulesPayload(texts: ReplyTexts(), rules: [rule(" إضاءة ", link: "http://example.com/a")])
    #expect(payload.reels.map(\.keyword) == ["إضاءة"])
    #expect(payload.reels.map(\.link) == ["https://example.com/a"])
    #expect(payload.reels.map(\.since) == ["2027-01-15T08:00:00.250Z"])
  }

  @Test func aRuleCanBeForEveryComment() throws {
    var everyone = rule("")
    #expect(RulesPayload(texts: ReplyTexts(), rules: [everyone]).reels.isEmpty)
    everyone.answers = .any
    let line = try #require(RulesPayload(texts: ReplyTexts(), rules: [everyone]).reels.first)
    #expect(line.any == true && line.keyword == "")
    #expect(RulesPayload(texts: ReplyTexts(), rules: [rule()]).reels.first?.any == nil, "an older service knows nothing of it")
    var like = rule("موقع")
    like.answers = .similar
    let sent = try #require(RulesPayload(texts: ReplyTexts(), rules: [like]).reels.first)
    #expect(sent.like == true && sent.any == nil && line.like == nil)
  }

  /// The service is held to the same file.
  @Test func theAppAnswersAsTheServiceDoes() throws {
    struct Case: Decodable { let keyword, text: String, exact, similar: Bool }
    for word in try JSONDecoder().decode([Case].self, from: Data(contentsOf: repoRoot.appending(path: "shared/cases/words.json"))) {
      #expect(WordMatch.answers(.word, keyword: word.keyword, text: word.text) == word.exact, "\(word.keyword) | \(word.text)")
      #expect(WordMatch.answers(.similar, keyword: word.keyword, text: word.text) == word.similar, "like \(word.keyword) | \(word.text)")
      #expect(WordMatch.answers(.any, keyword: word.keyword, text: word.text))
    }
    #expect(!WordMatch.answers(.similar, keyword: "", text: "موقع"))
  }

  /// The service refuses the whole list for one bad line, and that would stop every other reel.
  @Test func aRuleTheServiceWouldRefuseIsLeftOut() {
    let good = rule()
    let bad = [rule("  "), rule(String(repeating: "س", count: 51)), rule(link: "ftp://example.com/a")]
    #expect(RulesPayload(texts: ReplyTexts(), rules: bad + [good]).reels.map(\.id) == [good.id])
  }

  @Test func theFileMessageHasRoomForTwoMoreButtons() throws {
    var texts = ReplyTexts()
    let old = try JSONSerialization.data(withJSONObject: ["publicReplies": ["أ"], "opening": "أ", "openingButton": "أ", "gate": "أ", "gateButton": "أ", "final": "أ", "finalButton": "أ"])
    #expect(try JSONDecoder().decode(ReplyTexts.self, from: old).extraButtons.isEmpty, "texts saved before there were any")
    #expect(!String(decoding: try JSONEncoder().encode(texts), as: UTF8.self).contains("extraButtons"), "an older service hears nothing of them")
    texts.extraButtons = [.init(title: "موقعي", link: "example.com/a")]
    #expect(texts.problems.isEmpty)
    let sent = RulesPayload(texts: texts, rules: []).texts.extraButtons
    #expect(sent.map(\.link) == ["https://example.com/a"], "the service takes whole addresses only")
    #expect(try JSONDecoder().decode(ReplyTexts.self, from: JSONEncoder().encode(texts)) == texts)
    texts.extraButtons[0].link = "مش رابط"
    #expect(texts.problems == [.badButton(0)])
    texts.extraButtons[0] = .init(title: " ", link: "example.com")
    #expect(texts.problems == [.badButton(0)])
    texts.extraButtons = Array(repeating: .init(title: "أ", link: "example.com"), count: 3)
    #expect(texts.problems == [.tooManyButtons])
  }

  @Test func nobodyIsAskedToFollowWhenThatIsOff() {
    let rules = [rule()]
    #expect(RulesPayload(texts: ReplyTexts(), rules: rules).reels.map(\.followersOnly) == [true])
    #expect(RulesPayload(texts: ReplyTexts(), rules: rules, asksToFollow: false).reels.map(\.followersOnly) == [false])
  }

  /// The upload ends long before the reel is public, and this Mac can be off by then.
  @Test func aVideoOnYouTubeIsInTheRulesOnceItIsUploaded() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = Reel(title: "ر", videoPath: "v", replyKeyword: "دليل", replyLink: URL(string: "https://example.com/a"))
      let entry = try await store.save(ReelDraft(reel: reel, platforms: [.youtube]), at: .now)
      #expect(try await store.replyRules().first?.videoIDs == [])
      var upload = YouTubeUpload(attempt: 1, size: 1, for: YouTubeKeys(clientID: "c", clientSecret: "s"))
      upload.videoID = "V1"
      try await store.save(upload, of: entry.posts[0].id)
      let rules = try await store.replyRules()
      #expect(rules.first?.videoIDs == ["V1"])
      #expect(RulesPayload(texts: ReplyTexts(), rules: rules).reels.first?.videoIds == ["V1"])
      #expect(RulesPayload(texts: ReplyTexts(), rules: [rule()]).reels.first?.videoIds == nil)
    }
  }

  @Test func textsSayWhatIsWrong() {
    var texts = ReplyTexts()
    #expect(texts.problems.isEmpty)
    texts.openingButton = String(repeating: "س", count: 21)
    texts.final = "  "
    texts.publicReplies = ["تمام", ""]
    #expect(texts.problems == [.tooLong(.openingButton), .empty(.final)])
    #expect(RulesPayload(texts: texts, rules: []).texts.publicReplies == ["تمام"], "an Enter at the end is not a reply")
    texts = ReplyTexts()
    texts.publicReplies = []  // no public reply is a choice
    #expect(texts.problems.isEmpty)
  }

  @Test func noEmojiInTheTextsWeWrote() {
    let all = ReplyTexts.Part.allCases.flatMap { ReplyTexts()[$0] }.joined()
    #expect(!all.unicodeScalars.contains { $0.properties.isEmojiPresentation })
  }
}

@Suite struct ReplyStoreTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func everyReelWithAWordAndALinkHasARule() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel(createdAt: now)
      try await store.save(reel)
      try await store.save(Reel(title: "من غير رد", videoPath: "v"))
      let rules = try await store.replyRules()
      #expect(rules.map(\.id) == [reel.id])
      #expect(rules.first?.isOn == true && rules.first?.mediaIDs == [] && rules.first?.since == now)
    }
  }

  @Test func turningRepliesOffKeepsTheApproval() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel()
      try await store.save(reel)
      let post = try await store.addApproved(reel, due: now)
      try await store.setReplies(false, for: reel.id)
      #expect(try await store.replyRules().map(\.isOn) == [false])
      #expect(try await store.posts() == [post])
      // The reel's own page saves the reel without knowing about the switch.
      var edited = reel
      edited.caption = "جديد"
      try await store.save(edited)
      #expect(try await store.replyRules().map(\.isOn) == [false])
    }
  }

  @Test func aPublishedReelCanGetANewLink() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel()
      try await store.save(reel)
      let post = try await store.addApproved(reel, due: now)
      var changed = try #require(try await store.replyRules().first)
      changed.link = URL(string: "https://example.com/new")!
      // Before it goes out, the reel's page is the place: the reply was approved with it.
      await #expect(throws: StoreError.notEditable) { try await store.save(changed) }
      try await store.apply(.start, to: post.id, at: now)
      try await store.apply(.succeed, to: post.id, at: now)
      try await store.save(changed)
      #expect(try await store.replyRules().map(\.link) == [changed.link])
      #expect(try await store.posts().map(\.status) == [.published])
    }
  }

  @Test func oldPostsCanBeAddedChangedAndRemoved() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      var old = rule()
      try await store.save(old)
      #expect(try await store.replyRules() == [old])
      (old.keyword, old.isOn) = ("خطة", false)
      try await store.save(old)
      #expect(try await store.replyRules() == [old])
      try await store.setReplies(true, for: old.id)
      #expect(try await store.replyRules().map(\.isOn) == [true])
      try await store.deleteOldPost(old.id)
      #expect(try await store.replyRules().isEmpty)
    }
  }

  @Test func theWordIsOnThePageTooOnceTheReelIsOutThere() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let old = ReplyRule(title: "قديم", keyword: "دليل", link: URL(string: "https://example.com/a")!, mediaIDs: [], pageIDs: ["777"])
      try await store.save(old)
      #expect(try await store.replyRules() == [old])
      let reel = Reel(title: "ر", videoPath: "v", replyKeyword: "ملف", replyLink: URL(string: "https://example.com/b"))
      let entry = try await store.save(ReelDraft(reel: reel, platforms: [.facebook]), at: .now)
      #expect(try await store.replyRules().first?.pageIDs == [])
      try await store.outOnPageForTests(entry.posts[0].id, as: "888")
      let rules = try await store.replyRules()
      #expect(rules.map(\.pageIDs) == [["888"], ["777"]])
      #expect(RulesPayload(texts: ReplyTexts(), rules: rules).reels.map(\.pageIds) == [["888"], ["777"]])
    }
  }

  @Test func aVideoThatWasOnTheChannelCanHaveAWord() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      var video = ReplyRule(title: "فيديو", keyword: "دليل", link: URL(string: "https://example.com/a")!, mediaIDs: [], videoIDs: ["AEvpx-46mJc"])
      try await store.save(video)
      #expect(try await store.replyRules() == [video])
      video.keyword = "ملف"
      try await store.save(video)
      #expect(try await store.replyRules() == [video])
      let line = try #require(RulesPayload(texts: ReplyTexts(), rules: [video]).reels.first)
      #expect(line.mediaIds == [] && line.videoIds == ["AEvpx-46mJc"])
    }
  }

  @Test func theLogIsKeptOnceAndGoesOnFromTheLastLine() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      #expect(try await store.lastReplyNumber() == 0)
      let rows = (1...3).map {
        ReplyLogEntry(id: $0, ruleID: UUID(), username: "fan\($0)", comment: "إضاءة", result: .sent, at: now)
      }
      try await store.add(rows)
      try await store.add(rows)
      #expect(try await store.lastReplyNumber() == 3)
      #expect(try await store.replyLog(limit: 2).map(\.id) == [3, 2])
      #expect(try await store.replyLog(limit: 9).last == rows[0])
      try await store.forgetOldPeople(at: now.addingTimeInterval(91 * 86400))
      let old = try await store.replyLog(limit: 9)
      #expect(old.count == 3 && old.allSatisfy { $0.username.isEmpty && $0.comment.isEmpty && $0.result == .sent })
      try await store.forgetReplyLog()
      #expect(try await store.lastReplyNumber() == 0)
    }
  }

  @Test func settingsAreKept() async throws {
    try await withTemporaryDirectory { directory in
      var texts = ReplyTexts()
      texts.final = "الملف أهو"
      try await ReelStore(directory: directory).set(texts, for: .replyTexts)
      let store = try ReelStore(directory: directory)
      #expect(try await store.setting(.replyTexts, as: ReplyTexts.self) == texts)
      #expect(try await store.setting(.serviceAddress, as: URL.self) == nil)
      try await store.set(URL?.none, for: .replyTexts)
      #expect(try await store.setting(.replyTexts, as: ReplyTexts.self) == nil)
    }
  }
}

extension ReplyRulesTests {
  @Test func tooManyRulesKeepTheOnesThatAreOn() {
    let off = (0..<3).map { _ in rule(isOn: false) }
    let on = (0..<RulesPayload.most).map { _ in rule() }
    let sent = RulesPayload(texts: ReplyTexts(), rules: off + on).reels
    #expect(sent.map(\.id) == on.map(\.id))
  }

  /// It speaks to people in the customer's name, so nothing is on until they turn it on.
  @Test func otherAnswersStartOffAndGoWithTheRules() throws {
    var auto = AutoReplies()
    #expect(!auto.messages && !auto.comments && auto.isGood)
    auto.turnOnComments(at: Date(timeIntervalSince1970: 0))
    let json = String(decoding: try JSONEncoder().encode(RulesPayload(texts: ReplyTexts(), auto: auto, rules: [])), as: UTF8.self)
    #expect(json.contains(#""comments":true"#) && json.contains("1970-01-01"))
    for bad in [[], ["تمام", " "], Array(repeating: "س", count: 6), [String(repeating: "س", count: 301)]] {
      auto.commentReplies = bad
      #expect(!auto.isGood)
    }
  }
}

extension ReelStore {
  fileprivate func outOnPageForTests(_ post: UUID, as id: String) throws {
    try database.run("UPDATE posts SET status = 'published', external_id = ? WHERE id = ?", [.text(id), .text(post.uuidString)])
  }
}
