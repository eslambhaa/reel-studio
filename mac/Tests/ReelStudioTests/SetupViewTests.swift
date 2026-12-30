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

  /// By the names Meta shows. And no line starts with a Latin word: it would be laid out backwards.
  @Test func theScreensNameWhatMetaShows() {
    func words(_ guide: Guide) -> String { guide.screens.map { ([$0.title, $0.detail] + $0.names).joined(separator: "\n") }.joined(separator: "\n") }
    let instagram = words(.instagram)
    for name in ["business portfolio", "Instagram Tester", "Create app", "Login URL", "redirect URL", "Never", "System-user access token",
      "instagram_basic", "instagram_content_publish", "instagram_manage_comments", "instagram_manage_messages", "instagram_manage_insights"] { #expect(instagram.contains(name), "\(name)") }
    for name in ["Verify and save", "comments", "messages", "messaging_postbacks", "Publish"] { #expect(words(.replies).contains(name), "\(name)") }
    for name in ["Verify and save", "Subscribed", "feed", "messages", "messaging_postbacks", "Allow people to message your Page"] { #expect(words(.pageReplies).contains(name), "\(name)") }
    for guide in [Guide.shared, .facebook] {
      for name in ["Manage everything on your Page", "Valid OAuth Redirect URIs", "pages_manage_posts", "pages_messaging", "read_insights"] { #expect(words(guide).contains(name), "\(name)") }
      #expect(guide.screens.contains { $0.end == .secret } == (guide == .facebook), "Instagram's app is known already")
    }
    for guide in Guide.allCases {
      let screens = guide.screens
      #expect(screens.allSatisfy { $0.title.first?.isASCII == false && $0.detail.first?.isASCII == false && $0.title.count < 45 })
      #expect(Set(screens.map(\.id)).count == screens.count)
      for screen in screens { #expect(GuidePicture.image(screen.id) != nil, "\(screen.id) has no picture") }
      #expect(guide.stages(of: screens.count).map(\.count).reduce(0, +) == screens.count)
    }
  }

  @Test func eachScreenOpensItsOwnPlace() {
    #expect(Guide.url(.basic, app: "11").absoluteString == "https://developers.facebook.com/apps/11/settings/basic/")
    #expect(Guide.url(.login, app: "11").absoluteString.hasSuffix("/apps/11/use_cases/customize/Unified-Login-API-Setup/?use_case_enum=INSTAGRAM_BUSINESS"))
    #expect(Guide.url(.messenger, app: "11").absoluteString.hasSuffix("/apps/11/use_cases/customize/messenger_api_settings/?use_case_enum=FACEBOOK_MESSAGING"))
    #expect(Guide.url(.pageSettings, app: nil).absoluteString == "https://www.facebook.com/settings/?tab=how_people_find_and_contact_you")
    #expect(Guide.url(.publish, app: nil) == SetupLinks.meta && Guide.url(.publish, app: "../x") == SetupLinks.meta)
  }

  /// The secret is never written on this Mac, so after a restart it alone is asked for again.
  @Test func theGuideGoesOnFromWhereItStopped() async {
    let suite = "guide-\(UUID())"
    defer { UserDefaults.discard(suite) }
    let defaults = UserDefaults(suiteName: suite)!
    var login = MetaLogin(defaults: defaults)
    func finish(_ ids: String...) { for id in ids { login.finish(Guide.instagram.screens.firstIndex { $0.id == id }!, of: .instagram, "s") } }
    func now(_ connected: String = "s", known: Bool = false) -> String? {
      let (screens, at) = (Guide.instagram.screens, login.at(.instagram, connected, known: known))
      return at < screens.count ? screens[at].id : nil
    }
    #expect(now() == "name" && now(known: true) == nil)
    finish("name", "create", "business", "finish")
    #expect(await login.paste("https://example.com", for: .address, .instagram, known: nil, nil) != nil)
    #expect(await login.paste("https://developers.facebook.com/apps/11/dashboard/", for: .address, .instagram, known: nil, nil) == nil)
    finish("address")
    #expect(await login.paste("https://x/y", for: .secret, .instagram, known: nil, nil) != nil)
    #expect(await login.paste(" abc ", for: .secret, .instagram, known: nil, nil) == nil && login.secrets[.instagram] == "abc")
    finish("secret", "invite")
    #expect(now() == "accept" && now("other") == "name", "another service has another address to paste")
    login = MetaLogin(defaults: defaults)
    #expect(now() == "secret" && login.secrets.isEmpty)
    #expect(!"\(defaults.persistentDomain(forName: suite) ?? [:])".contains("abc"))
    login.secrets[.instagram] = "abc"
    finish("secret")
    #expect(now() == "accept")
    let link = { (id: String) in "https://www.facebook.com/dialog/oauth?client_id=\(id)&config_id=22" }
    #expect(await login.paste(link("12"), for: .link, .instagram, known: nil, nil) != nil, "of another app")
    #expect(login.app(.instagram, known: nil) == nil && login.app(.instagram, known: "11") != nil)
    #expect(await login.paste(link("11"), for: .link, .instagram, known: nil, nil) == nil)
    #expect(login.app(.instagram, known: nil) == MetaApp(appId: "11", appSecret: "abc", configId: "22"))
    login.goBack(to: .secret, .instagram)
    #expect(now() == "secret" && now(known: true) == "secret")
  }

  private func withLogin(_ body: @MainActor (MetaLogin, @MainActor (MetaLogin) -> String?) async throws -> Void) async rethrows {
    let suite = "guide-\(UUID())"
    defer { UserDefaults.discard(suite) }
    try await body(MetaLogin(defaults: UserDefaults(suiteName: suite)!)) { login in
      let (screens, at) = (Guide.instagram.screens, login.at(.instagram, "s", known: login.isKnown(.instagram, apps: [.instagram: "11"], instagrams: "11")))
      return at < screens.count ? screens[at].id : nil
    }
  }

  /// Meta's form starts over when it is opened again, so the screens after it are walked through again too.
  @Test func goingBackWalksForwardOneByOne() async {
    await withLogin { login, now in
      #expect(now(login) == nil, "known")
      func at(_ id: String) -> Int { Guide.instagram.screens.firstIndex { $0.id == id }! }
      login.walk(from: at("configuration"), .instagram, "s")
      for id in ["configuration", "token", "assets", "permissions", "redirect", "link"] {
        #expect(now(login) == id)
        login.finish(at(id), of: .instagram, "s")
      }
      #expect(now(login) == nil)
      login.goBack(to: .secret, .instagram)
      login.finish(at("secret"), of: .instagram, "s")
      #expect(now(login) == nil, "only the secret was asked for")
    }
  }

  @Test func anotherAppStartsFromItsOwnScreens() async {
    await withLogin { login, now in
      func at(_ id: String) -> Int { Guide.instagram.screens.firstIndex { $0.id == id }! }
      login.finish(at("link"), of: .instagram, "s")
      login.walk(from: at("address"), .instagram, "s")
      #expect(await login.paste("https://developers.facebook.com/apps/12/", for: .address, .instagram, known: "11", nil) == nil)
      login.finish(at("address"), of: .instagram, "s")
      #expect(now(login) == "secret")
      login.secrets[.instagram] = "x"
      login.finish(at("secret"), of: .instagram, "s")
      #expect(now(login) == "invite" && login.app(.instagram, known: "11") == nil)
    }
  }

  @Test func aNewLoginLinkOfTheKnownAppIsUsed() async {
    await withLogin { login, _ in
      #expect(login.app(.instagram, known: "11") == nil)
      #expect(await login.paste("https://www.facebook.com/dialog/oauth?client_id=11&config_id=33", for: .link, .instagram, known: "11", nil) == nil)
      #expect(login.app(.instagram, known: "11") == MetaApp(appId: "11", configId: "33"), "the service has the secret")
    }
  }

  @Test func thePageMovesToItsOwnAppAndTheChoiceIsKept() {
    let suite = "guide-\(UUID())"
    defer { UserDefaults.discard(suite) }
    let login = MetaLogin(defaults: UserDefaults(suiteName: suite)!)
    let apps: [Platform: String] = [.instagram: "11", .facebook: "11"]
    #expect(login.guide(.facebook, apps: apps, instagrams: "11") == .shared && login.isKnown(.shared, apps: apps, instagrams: "11"))
    login.hasOwnApp = true
    let again = MetaLogin(defaults: UserDefaults(suiteName: suite)!)
    #expect(again.guide(.facebook, apps: apps, instagrams: "11") == .facebook && !again.isKnown(.facebook, apps: apps, instagrams: "11"))
    #expect(login.guide(.facebook, apps: [.facebook: "12"], instagrams: nil) == .facebook && login.isKnown(.facebook, apps: [.facebook: "12"], instagrams: nil))
  }

  @Test func theSignalsCanBeSetUpAgain() {
    let suite = "guide-\(UUID())"
    defer { UserDefaults.discard(suite) }
    let login = MetaLogin(defaults: UserDefaults(suiteName: suite)!)
    for index in Guide.replies.screens.indices { login.finish(index, of: .replies, "s 11") }
    login.repliesAsked = "s 11"
    #expect(login.at(.replies, "s 11", known: false) == 4 && login.at(.replies, "s 12", known: false) == 0, "another app has its own")
    login.restartReplies()
    #expect(login.at(.replies, "s 11", known: false) == 0 && login.repliesAsked == nil)
  }

  /// The page's signals have an address of their own at Meta, so each service and each app goes through them.
  @Test func thePagesRepliesHaveTheirOwnScreens() {
    let suite = "guide-\(UUID())"
    defer { UserDefaults.discard(suite) }
    let login = MetaLogin(defaults: UserDefaults(suiteName: suite)!)
    #expect(Guide.pageReplies.place == .facebook && Guide.pageReplies.screens.allSatisfy { $0.copy != .connected })
    #expect(!login.isKnown(.pageReplies, apps: [.facebook: "11"], instagrams: "11"), "a known app says nothing about its signals")
    for index in Guide.pageReplies.screens.indices { login.finish(index, of: .pageReplies, "s 11") }
    #expect(login.at(.pageReplies, "s 11", known: false) == 4 && login.at(.pageReplies, "s 12", known: false) == 0)
    login.goBack(to: "pageMessages", .pageReplies)
    #expect(login.at(.pageReplies, "s 11", known: false) == 3)
    login.finish(3, of: .pageReplies, "s 11")
    #expect(login.at(.pageReplies, "s 11", known: false) == 4)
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
    await model.open(.pageSignals)
    #expect(model.screen == .accounts && model.wantedForm == .pageSignals)
    model.metaLogin.finish(1, of: .pageReplies, "s 11")
    await model.open(.pageSignals)
    #expect(model.metaLogin.at(.pageReplies, "s 11", known: false) == 2, "it goes on from where it stopped")
  }
}
