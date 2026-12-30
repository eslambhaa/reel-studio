import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct RepliesWordsTests {
  private func status(_ json: String = "") throws -> ReplyStatus {
    try JSONDecoder().decode(
      ReplyStatus.self,
      from: Data(#"{"version": 1, "connected": true, "username": "creator", "reels": 2\#(json)}"#.utf8))
  }

  /// A problem always comes with the way out.
  @Test func everyStateSaysWhatItIsAndWhatToDo() throws {
    let states: [Replies.State] =
      [
        .notInstalled, .notConnected, .unconfirmed(isSubscribed: true), .unconfirmed(isSubscribed: false), .unknown(isBehind: false), .unknown(isBehind: true),
        .working(try status()),
      ] + Replies.Stop.allCases.map { .stopped($0) }
    var seen: Set<String> = []
    for state in states {
      let words = state.words(now: .now)
      #expect(!words.title.isEmpty && !words.detail.isEmpty && seen.insert(words.title + words.detail).inserted)
      for term in ["token", "webhook", "API", "Worker", "توكن"] {
        #expect(!(words.title + words.detail).localizedCaseInsensitiveContains(term), "\(state)")
      }
    }
    #expect(Replies.State.notInstalled.words(now: .now).fix == .install)
    #expect(Replies.State.notConnected.words(now: .now).fix == .connect)
    #expect(Replies.State.stopped(.expired).words(now: .now).fix == .connect)
    #expect(Replies.State.stopped(.notOurs).words(now: .now).fix == .install)
    #expect(Replies.State.working(try status()).words(now: .now).fix == nil)
  }

  /// "Working" is only said after Instagram has answered.
  @Test func aNewServiceSaysItIsStarting() throws {
    let starting = Replies.State.working(try status()).words(now: .now)
    let checked = Replies.State.working(try status(#", "lastCheck": "2026-12-27T12:00:00.000Z""#)).words(now: .now)
    #expect(starting.title != checked.title)
    #expect(checked.detail.contains("creator"))
  }

  @Test func everyFailureHasWords() {
    let install: [InstallError] = [
      .badKey, .missingPermission, .noAccount, .severalAccounts, .offline, .refused("d1/database 400 7406"), .notReady,
    ]
    let connect: [ServiceError] = [
      .offline, .broken, .wrongKey, .notOurs, .refused("expired"), .refused("refused"), .refused("unreachable"),
      .refused("new reason"),
    ]
    let words = (install as [any Error] + connect).map(Failure.setup)
    #expect(words.allSatisfy { !$0.isEmpty })
    #expect(Set(install.map { Failure.setup($0) }).count == install.count)
    // An Arabic line that starts with a Latin word is laid out backwards.
    #expect(words.allSatisfy { $0.first?.isASCII == false })
    #expect(Failure.setup(InstallError.refused("d1/database 400 7406")).contains("d1/database 400 7406"))
  }

  @Test func everyResultAndTextPartHasAName() {
    for part in ReplyTexts.Part.allCases { #expect(!part.title.isEmpty) }
    let results: [ReplyResult] = [.sent, .failed, .askedToFollow, .fileSent]
    #expect(Set(results.map(\.badge.text)).count == results.count)
  }

  @Test func aFormNeedsAPostAWordAndALink() {
    var form = RuleForm()
    #expect(form.rule == nil)
    form.post = ("179", "أول ريل")
    form.keyword = " إضاءة "
    form.link = "example.com/a"
    #expect(form.rule?.mediaIDs == ["179"] && form.rule?.title == "أول ريل")
    #expect(form.rule?.link.absoluteString == "https://example.com/a")
    form.keyword = String(repeating: "س", count: 51)
    #expect(form.rule == nil)
    form.keyword = "إضاءة"
    form.platform = .youtube
    #expect(form.rule == nil, "it was a post on Instagram")
    form.post = ("AEvpx-46mJc", "فيديو")
    let video = form.rule
    #expect(video?.mediaIDs == [] && video?.videoIDs == ["AEvpx-46mJc"] && video?.onlyPlatform == .youtube)
    #expect(RuleForm(video!).platform == .youtube)
    form.platform = .facebook
    form.post = ("888", "ريل الصفحة")
    #expect(form.rule?.pageIDs == ["888"] && form.rule?.onlyPlatform == .facebook && RuleForm(form.rule!).platform == .facebook)
    form = RuleForm(ReplyRule(title: "ر", keyword: "ك", link: URL(string: "https://a.com")!, mediaIDs: []))
    form.link = "مش رابط"
    #expect(form.rule == nil)
  }

  private func old(_ title: String, _ keyword: String, link: String = "https://a.com", answers: ReplyRule.Answers = .any, on platform: Platform = .instagram, isOn: Bool = true) -> ReplyRule {
    ReplyRule(title: title, keyword: keyword, answers: answers, link: URL(string: link)!, isOn: isOn, mediaIDs: platform == .instagram ? ["1"] : [],
      videoIDs: platform == .youtube ? ["v"] : [], pageIDs: platform == .facebook ? ["2"] : [])
  }

  /// The same reel was added once for each platform.
  @Test func aReelIsOneLineWhereverItIs() {
    let reel = ReplyRule(title: "ريل", keyword: "ملف", link: URL(string: "https://a.com")!, mediaIDs: ["9"], pageIDs: ["8"])
    let rules = [reel, old("دليل", "stack"), old("دليل", "Stack ", on: .youtube, isOn: false), old("دليل", "stack", link: "https://b.com"),
      old("دليل", "stack", answers: .word), old("ريل", "ملف", answers: .word, on: .youtube)]
    let lines = ReplyReel.group(rules, own: [reel.id])
    #expect(lines.map(\.rules.count) == [1, 2, 1, 1, 1], "one of the app's reels is a line of its own")
    #expect(lines[0].platforms == [.instagram, .facebook] && lines[1].platforms == [.instagram, .youtube])
    #expect(lines[1].isOn, "it still answers on one of them")
    let twins = ReplyReel.group([old("ريل من غير كابشن", "ملف"), old("ريل من غير كابشن", "ملف"), old("ريل من غير كابشن", "ملف", on: .youtube)], own: [])
    #expect(twins.map(\.rules.count) == [2, 1], "two on one platform are two reels")
    #expect(lines.filter { $0.matches("STA") }.count == 3 && lines.filter { $0.matches(" ريل ") }.count == 2 && lines.allSatisfy { $0.matches("  ") })
  }

  @Test func aFormKnowsWhetherAnythingWasTyped() {
    var form = RuleForm([old("د", "كلمة"), old("د", "كلمة", on: .youtube)])
    #expect(!form.isNew && !form.isChanged && !form.isOnlyYouTube)
    form.keyword = "تانية"
    #expect(form.isChanged)
    form.keyword = "كلمة"
    form.answers = .similar
    #expect(form.isChanged)
    #expect(RuleForm([old("د", "ك", on: .youtube)]).isOnlyYouTube)
    var new = RuleForm()
    #expect(!new.isChanged)
    new.link = "a.com"
    #expect(new.isChanged)
    var (forAll, followers) = (old("د", "كلمة", on: .facebook), old("د", "كلمة"))
    (forAll.followersOnly, followers.followersOnly) = (false, true)
    var both = RuleForm([followers, forAll])
    both.keyword = "تانية"
    #expect(both.rules(over: [])?.map(\.followersOnly) == [true, false], "only what was changed")
    both.followersOnly = false
    #expect(both.rules(over: [])?.map(\.followersOnly) == [false, false])
    var newest = RuleForm(forNewest: true)
    newest.post = ("179", "آخر ريل")
    #expect(!newest.isChanged && newest.title != RuleForm().title, "chosen by itself, so nothing is lost")
    newest.isPicked = true
    #expect(newest.isChanged)
    for change in [{ $0.answers = .any }, { $0.followersOnly = false }] as [(inout RuleForm) -> Void] {
      var form = RuleForm()
      change(&form)
      #expect(form.isChanged)
    }
  }

  /// "stack" on Instagram and "Stack" on YouTube are one line on the page.
  @Test func aWordNobodyChangedStaysAsItIs() {
    var form = RuleForm([old("د", "stack"), old("د", "Stack", on: .youtube)])
    form.link = "https://b.com"
    #expect(form.rules(over: [])?.map(\.keyword) == ["stack", "Stack"])
    form.keyword = "جديدة"
    #expect(form.rules(over: [])?.map(\.keyword) == ["جديدة", "جديدة"])
  }

  @Test func onlyTheLastReelIsChosenByItself() {
    let posts = ["new", "older"].map { AccountPost(id: $0, caption: $0, permalink: "") }
    var form = RuleForm(forNewest: true)
    form.chooseNewest(of: posts, answered: ["new"])
    #expect(form.post == nil, "an older one is not what was asked for")
    form.chooseNewest(of: posts, answered: ["older"])
    #expect(form.post?.id == "new")
    form.chooseNewest(of: [posts[1]], answered: [])
    #expect(form.post?.id == "new", "what is chosen stays")
    var other = RuleForm()
    other.chooseNewest(of: posts, answered: [])
    #expect(other.post == nil)
  }

  @Test func aReelIsFoundByAnyOfItsWords() {
    let posts = [("1", "إزاي تشغّل AI Agents\nالتفاصيل في الكومنتات"), ("2", "5 سيرفرات مجانية"), ("3", "")].map {
      AccountPost(id: $0.0, caption: $0.1, permalink: "")
    }
    #expect(posts.matching("ازاي تشغل").map(\.id) == ["1"])
    #expect(posts.matching("agents").map(\.id) == ["1"])
    #expect(posts.matching("التفاصيل").map(\.id) == ["1"])
    #expect(posts.matching("  ").count == 3)
    #expect(posts.matching("مش موجود").isEmpty)
  }

  @Test func onePersonOnOneReelIsOneLine() {
    let (reel, other, now) = (UUID(), UUID(), Date.now)
    func entry(_ id: Int, _ name: String, _ comment: String, _ result: ReplyResult, _ rule: UUID) -> ReplyLogEntry {
      ReplyLogEntry(id: id, ruleID: rule, username: name, comment: comment, result: result, at: now)
    }
    let visits = ReplyVisit.group([
      entry(7, "", "", .fileSent, reel), entry(6, "", "", .askedToFollow, reel), entry(5, "sara", "", .fileSent, reel),
      entry(4, "ali", "خطة", .sent, reel), entry(3, "sara", "", .askedToFollow, reel), entry(2, "sara", "إضاءة", .sent, reel), entry(1, "sara", "خطة", .sent, other),
    ])
    #expect(visits.map(\.id) == [7, 6, 5, 4, 1])
    #expect(visits[2].comment == "إضاءة" && visits[2].last.result == .fileSent)
  }

  @Test func thePhoneShowsWhatTheServiceSends() {
    var texts = ReplyTexts()
    texts.extraButtons = [.init(title: "موقعي", link: "example.com")]
    let whole = ReplyLine.conversation(texts, asksToFollow: true)
    #expect(whole.map(\.step) == [.opening, .opening, .gate, .gate, .file])
    #expect(whole.map(\.isTheirs) == [false, true, false, true, false])
    #expect(whole.last?.buttons == [texts.finalButton, "موقعي"])
    #expect(ReplyLine.conversation(texts, asksToFollow: false).map(\.step) == [.opening, .opening, .file])
    #expect(Set(whole.map(\.id)).count == whole.count)
  }
}
