import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct SetupViewTests {
  @Test func theCloudflareLinkAsksForTheThreePermissions() throws {
    let parts = try #require(URLComponents(url: SetupLinks.cloudflareKey, resolvingAgainstBaseURL: false))
    let value = try #require(parts.queryItems?.first { $0.name == "permissionGroupKeys" }?.value)
    let keys = try JSONDecoder().decode([[String: String]].self, from: Data(value.utf8))
    #expect(keys.map { $0["key"] } == ["workers_scripts", "workers_kv_storage", "d1"])
    #expect(keys.allSatisfy { $0["type"] == "edit" })
    #expect(SetupLinks.cloudflareKey.absoluteString.contains("%5B%7B%22key%22"))
  }

  @Test func theSetupIsRememberedAndSeesWhatWorks() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    let library = try Library(directory: directory)
    let model = AppModel(replies: Replies(secrets: secrets)) { library }
    await model.load()
    await model.replies.refresh(in: library.store)
    await model.noteSetup()
    #expect(model.setup.current == .account && model.hasReadSetup)
    await model.confirmAccount()
    try await library.store.add([
      ReplyLogEntry(id: 1, ruleID: UUID(), username: "f", comment: "", result: .fileSent, at: .now)
    ])
    let again = AppModel(replies: Replies(secrets: secrets)) { library }
    await again.load()
    await again.noteSetup()
    #expect(again.setup.current == .service)
    await again.replies.refresh(in: library.store)
    await again.noteSetup()
    #expect(again.setup.current == nil, "a file that arrived proves all of it")
    #expect(!again.report().contains("example"))
  }

  @Test func everyStepAndWaitHasWords() {
    #expect(Set(SetupStep.allCases.map(\.title)).count == 4 && Set(SetupStep.allCases.map(\.why)).count == 4)
    let results: [ReplyResult?] = [nil, .sent, .askedToFollow, .failed, .fileSent]
    #expect(Set(results.map(SetupView.waiting)).count == 5)
    #expect(Screen.setup.title != Screen.home.title && Screen.setup.tab == .accounts)
  }

  /// Meta gives new apps only the kind of key that needs the two numbers, so they are asked for from the start.
  @Test func theFormSaysWhatIsStillMissing() {
    var keys = InstagramKeys()
    #expect(keys.isFacebook && InstagramForm.missing(keys) == nil, "nothing typed, nothing to complain about")
    keys.token = "EAAabc"
    keys.appSecret = "s"
    #expect(!keys.isComplete)
    #expect(InstagramForm.missing(keys)?.contains("رقم التطبيق") == true && InstagramForm.missing(keys)?.contains("رقم حساب إنستجرام") == true)
    #expect(InstagramForm.missing(keys)?.contains("السري") == false)
    (keys.appID, keys.userID) = ("5", "100")
    #expect(keys.isComplete && InstagramForm.missing(keys) == nil)
    #expect(InstagramKeys(token: "IGabc", appSecret: "s").isComplete, "a key from an older app knows its own account")
  }

  /// The three an app at Meta cannot do without, by the names Meta shows. And no line starts with a Latin word: it would be laid out backwards.
  @Test func theInstagramStepsNameWhatMetaShows() {
    let all = SetupView.instagramSteps.joined(separator: "\n")
    for name in ["Business portfolio", "Instagram Tester", "Create configuration", "Verify and save", "Generate token",
      "instagram_basic", "instagram_content_publish", "instagram_manage_comments", "instagram_manage_messages", "instagram_manage_insights",
      "comments", "messages", "messaging_postbacks"] { #expect(all.contains(name), "\(name)") }
    #expect(SetupView.instagramSteps.allSatisfy { $0.first?.isASCII == false })
    // Published from the start: Meta wants the privacy address first, and hides what an unpublished app posts on Facebook.
    let privacy = SetupView.instagramSteps.firstIndex { $0.contains("سياسة الخصوصية") }
    #expect(privacy.map { SetupView.instagramSteps[$0 + 1].contains("Publish") } == true)
  }

  /// Google's own names, in the order its pages come. Seen on a real account on 2026-12-28: an ordinary app cannot be
  /// published any more without a website, and stops every 7 days until it is.
  @Test func youTubeStepsAreForAnAppOfOnesOwn() {
    let all = YouTubeForm.steps.joined(separator: "\n")
    var from = all.startIndex
    for name in ["Desktop app", "Continue", "Client ID", "Client secret", "personal-mode-app", "Enable"] {
      let found = all.range(of: name, range: from..<all.endIndex)
      #expect(found != nil, "\(name)")
      from = found?.upperBound ?? from
    }
    #expect(!all.contains("External") && !all.contains("Publish app"))
    #expect(YouTubeForm.steps.allSatisfy { $0.first?.isASCII == false })
    #expect(YouTubeForm.pages.map(\.url) == ["https://console.cloud.google.com/auth/overview/personal", "https://console.cloud.google.com/apis/library/youtube.googleapis.com", "https://console.cloud.google.com/apis/library/youtubeanalytics.googleapis.com"])
  }

  /// Seen on a real account on 2026-12-28: an app made for Instagram cannot ask for a page until it is given that use.
  @Test func facebookStepsStartWithWhatTheAppMayDo() {
    let all = AccountsView.facebookSteps.joined(separator: "\n")
    var from = all.startIndex
    for name in ["Add use cases", "Manage everything on your Page", "Customize", "Add a Permission", "Generate Access Token", "Extend Access Token"] {
      let found = all.range(of: name, range: from..<all.endIndex)
      #expect(found != nil, "\(name)")
      from = found?.upperBound ?? from
    }
    for name in ["pages_show_list", "pages_read_engagement", "pages_manage_posts"] { #expect(all.contains(name), "\(name)") }
    #expect(!all.contains("Page ID") && AccountsView.facebookSteps.allSatisfy { $0.first?.isASCII == false })
  }

  /// Someone new came to connect something. Every platform is there with its button, whatever else is missing.
  @Test func everyPlatformIsAlwaysOnTheAccountsPage() throws {
    let status = try JSONDecoder().decode(ReplyStatus.self, from: Data(#"{"version": 4, "connected": true, "username": "me", "reels": 0}"#.utf8))
    let states: [Replies.State] =
      [.loading, .notInstalled, .notConnected, .working(status), .unconfirmed(isSubscribed: true), .unknown(isBehind: false)] + Replies.Stop.allCases.map { .stopped($0) }
    for state in states {
      let lines = AccountLine.all(state, page: Publisher.Page.none, channel: nil)
      #expect(lines.map(\.platform) == [.instagram, .facebook, .youtube, .tiktok] && lines.allSatisfy { !$0.detail.isEmpty })
      if state.isConnected { #expect(lines[0].state == .on) }
      if [.notInstalled, .notConnected, .stopped(.expired), .stopped(.notOurs)].contains(state) { #expect(lines[0].state != .on, "\(state)") }
      #expect(lines[2].state == .off && lines[3].state == .byHand)
    }
    let new = AccountLine.all(.notInstalled, page: nil, channel: nil)
    #expect(new.map(\.state) == [.off, .off, .off, .byHand], "before the service there is no page to ask about, and its button is there")
    #expect(AccountLine.all(.working(status), page: .expired, channel: "قناتي").map(\.state) == [.on, .broken, .on, .byHand])
    #expect(AccountLine.all(.working(status), page: .on, channel: "قناتي", isChannelExpired: true)[2].state == .broken)
  }

  /// A button that says "connect" opens the way to connect.
  @Test func aFixOpensTheGuideFirstAndTheFormLater() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    let model = AppModel(replies: Replies(secrets: secrets, http: FakeHTTP { _, _ in .offline }.http, script: { nil }, pause: {})) { try Library(directory: directory) }
    await model.load()
    await model.noteSetup()
    await model.open(.connect)
    #expect(model.screen == .setup && model.wantedForm == nil)
    // The service was there and is lost, before Instagram was ever connected. The guide has passed that step.
    var over = SetupProgress()
    over.see(.service)
    try await model.library?.store.set(over, for: .setup)
    let later = AppModel(replies: Replies(secrets: secrets, http: FakeHTTP { _, _ in .offline }.http, script: { nil }, pause: {})) { try Library(directory: directory) }
    await later.load()
    await later.noteSetup()
    await later.open(.install)
    #expect(later.screen == .accounts && later.wantedForm == .install)
    await model.open(.facebook)
    #expect(model.screen == .accounts && model.wantedForm == .facebook)
  }
}
