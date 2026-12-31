import Foundation
import Testing

@testable import ReelStudio
@testable import ReelStudioCore

@MainActor @Suite struct SiteTests {
  let suite = "reelstudio-\(UUID())"
  let folder = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")

  func with(_ answer: @escaping @Sendable (FakeHTTP.Call, Int) -> FakeHTTP.Answer = { _, _ in .json(#"{"ok":true}"#) },
    _ body: @MainActor (Site, FakeHTTP, URL) async throws -> Void) async throws
  {
    let (defaults, secrets, server) = (UserDefaults(suiteName: suite)!, SecretStore(service: suite), FakeHTTP(answer))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      UserDefaults.discard(suite)
      try? secrets.remove(.site)
      try? FileManager.default.removeItem(at: folder)
    }
    #expect(Site(defaults: defaults) == nil, "nobody else sees any of it")
    defaults.set("files.example.com", forKey: Site.addressKey)
    let pdf = folder.appending(path: "wan.pdf")
    try Data("%PDF-1.4".utf8).write(to: pdf)
    try await body(try #require(Site(defaults: defaults, secrets: secrets, http: server.http)), server, pdf)
  }

  @Test func withoutASiteNothingChanges() {
    let new = NewReel(defaults: UserDefaults(suiteName: suite)!)
    #expect(new.linkText.isEmpty && new.draft.reel.answers == .word && new.isUntouched)
    UserDefaults.discard(suite)
  }

  @Test func everyNewReelStartsWithThePage() async throws {
    try await with { site, _, pdf in
      let new = NewReel(site: site)
      #expect(new.linkText == "https://files.example.com" && new.draft.reel.answers == .any && new.isUntouched)
      #expect(BatchForm(site: site).linkText == site.link && CarouselForm(site: site).isUntouched)
      await new.choose(pdf: pdf)
      #expect(new.file?.name == "wan.pdf" && !new.isUntouched)
      let id = new.file?.file.id
      new.file?.file.title = "اسم"
      await new.choose(pdf: pdf)
      #expect(new.file?.file.title == "اسم" && new.file?.file.id != id)
      await new.choose(pdf: folder.appending(path: "nothing.pdf"))
      #expect(new.file != nil && new.failure == SiteProblem.gone.text, "a bad file does not take the good one away")
    }
  }

  @Test func aWordChoosesWhatIsAnswered() {
    var draft = ReelDraft(reel: Reel(title: "", videoPath: ""), platforms: [])
    draft.reel.answers = .any
    draft.setKeyword("w", hasLink: true)
    #expect(draft.reel.answers == .word && draft.reel.replyKeyword == "w")
    draft.reel.answers = .similar
    draft.setKeyword("wa", hasLink: true)
    draft.setKeyword("", hasLink: true)
    #expect(draft.reel.answers == .similar && draft.reel.replyKeyword == nil, "chosen by hand")
    draft.setKeyword("w", hasLink: true)
    draft.reel.answers = .word
    draft.setKeyword(" ", hasLink: true)
    #expect(draft.reel.answers == .any)
    draft.setKeyword("w", hasLink: false)
    draft.setKeyword("", hasLink: false)
    #expect(draft.reel.answers == .word, "no link and no word: no reply")
  }

  /// The page where a saved reel is reviewed. No video is needed for this.
  @Test func theReviewPageFollowsTheWordToo() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = try Library(directory: folder)
    let reel = Reel(title: "x", videoPath: "v.mp4", replyLink: URL(string: "https://files.example.com"))
    let entry = try await library.store.save(ReelDraft(reel: reel, platforms: [.instagram]), at: .now)
    for hasSite in [true, false] {
      let editor = ReelEditor(entry, in: library, hasSite: hasSite)
      editor.draft.reel.answers = .any
      editor.linkText = ""
      #expect(editor.draft.reel.replyLink == nil && editor.draft.reel.answers == (hasSite ? .word : .any))
      editor.draft.reel.answers = .word
      editor.linkText = "files.example.com"
      #expect(editor.draft.reel.replyLink != nil && editor.draft.reel.answers == (hasSite ? .any : .word))
      _ = await editor.finishSaving()
    }
  }

  @Test func theKeyIsKeptOnlyWhenThePageTakesIt() async throws {
    try await with({ call, _ in call.headers["x-sync-key"] == "good" ? .json(#"{"ok":true}"#) : .json("", 403) }) { site, _, _ in
      await #expect(throws: SiteProblem.badKey) { try await site.connect("bad") }
      #expect(!site.hasKey)
      try await site.connect(" good\n")
      #expect(site.hasKey)
      try site.disconnect()
      #expect(!site.hasKey)
    }
  }

  @Test func theFileFollowsItsReel() async throws {
    try await with { site, server, pdf in
      let picked = try PickedFile(pdf, title: " دليل ")
      await #expect(throws: SiteProblem.noKey) { try await site.upload(picked, keyword: "") }
      try await site.connect("k")
      let link = try await site.upload(picked, keyword: "wan")
      var reel = Reel(title: "", videoPath: "")
      reel.replyLink = link
      func entry(_ status: PostStatus) -> ReelEntry {
        let post = Post(reelID: reel.id, platform: .instagram, status: status, scheduledAt: Date(timeIntervalSince1970: 1_800_000_000), approvedAt: nil)
        return ReelEntry.group([reel], [post])[0]
      }
      func told() async -> [String] { await server.calls.filter { $0.method == "PATCH" }.map(\.body) }
      await site.follow([entry(.awaitingApproval)])
      #expect(await told().isEmpty)
      await site.follow([entry(.scheduled)])
      await site.follow([entry(.scheduled)])
      let once = await told()
      #expect(once.count == 1 && once[0].contains("2027-01-15T08:00:00.000Z"), "told once")
      await site.follow([entry(.awaitingApproval)])
      #expect(await told().last?.contains("9999-12-31") == true, "taken back")
      await site.follow([])
      #expect(await told().count == 2)
      // Its reel is deleted before its time, and then after it.
      await site.follow([entry(.scheduled)])
      let due = Date(timeIntervalSince1970: 1_800_000_000)
      await site.follow([], at: due.addingTimeInterval(-60))
      let gone = await told()
      #expect(gone.count == 4 && gone.last?.contains("9999-12-31") == true)
      await site.follow([entry(.scheduled)])
      await site.follow([], at: due)
      #expect(await told().count == 5, "it was out: its file stays")
      // One that was put there from elsewhere.
      reel.replyLink = URL(string: "https://files.example.com/f/fwanfree2k026.pdf")
      await site.follow([entry(.awaitingApproval)], at: due)
      #expect(await told().count == 5)
    }
  }

  /// Taken back while the page is still being told about the approval.
  @Test func theNewestChangeIsTheOneThatStays() async throws {
    try await with { _, server, pdf in
      let (defaults, secrets) = (UserDefaults(suiteName: suite)!, SecretStore(service: suite))
      let (onItsWay, isOnItsWay) = AsyncStream<Void>.makeStream()
      let slow: HTTP = { request in
        if request.httpMethod == "PATCH" {
          isOnItsWay.yield()
          try await Task.sleep(for: .milliseconds(200))
        }
        return try await server.http(request)
      }
      let site = try #require(Site(defaults: defaults, secrets: secrets, http: slow))
      try await site.connect("k")
      var reel = Reel(title: "", videoPath: "")
      reel.replyLink = try await site.upload(PickedFile(pdf, title: "x"), keyword: "")
      func entries(_ status: PostStatus) -> [ReelEntry] {
        ReelEntry.group([reel], [Post(reelID: reel.id, platform: .instagram, status: status, scheduledAt: .now.addingTimeInterval(900), approvedAt: nil)])
      }
      let (approved, back) = (entries(.scheduled), entries(.awaitingApproval))
      Task { await site.follow(approved) }
      for await _ in onItsWay { break }
      Task { await site.follow(back) }
      await Task.yield()
      await site.settle()
      let told = await server.calls.filter { $0.method == "PATCH" }.map(\.body)
      #expect(told.count == 2 && told.last?.contains("9999-12-31") == true, "\(told)")
    }
  }

  @Test func aFileRemovedOnThePageIsForgotten() async throws {
    try await with({ call, _ in call.method == "PATCH" ? .json("", 404) : .json(#"{"ok":true}"#) }) { site, server, pdf in
      try await site.connect("k")
      var reel = Reel(title: "", videoPath: "")
      reel.replyLink = try await site.upload(PickedFile(pdf, title: "x"), keyword: "")
      let post = Post(reelID: reel.id, platform: .instagram, status: .scheduled, scheduledAt: .now, approvedAt: nil)
      for _ in 1...2 { await site.follow(ReelEntry.group([reel], [post])) }
      #expect(await server.calls.count { $0.method == "PATCH" } == 1)
    }
  }
}

#if DEBUG  // SampleVideo is not in release builds
  extension NewReelTests {
    @Test func theFileGoesUpWithTheReelAndItsLinkIsTheReply() async throws {
      try await with { library, video in
        let suite = "reelstudio-\(UUID())"
        let (defaults, secrets) = (UserDefaults(suiteName: suite)!, SecretStore(service: suite))
        defer {
          UserDefaults.discard(suite)
          try? secrets.remove(.site)
        }
        defaults.set("files.example.com", forKey: Site.addressKey)
        try secrets.set("k", for: .site)
        let server = FakeHTTP { _, number in number == 1 ? .offline : .json(#"{"ok":true}"#) }
        let new = NewReel(site: Site(defaults: defaults, secrets: secrets, http: server.http))
        await new.choose(video, in: library.media)
        let pdf = directory.appending(path: "wan.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)
        await new.choose(pdf: pdf)
        let id = try #require(new.file?.file.id)
        #expect(await new.save(in: library, at: now) == nil && new.failure == SiteProblem.noAnswer.text && new.file != nil)
        #expect(try await library.store.reels().isEmpty)
        _ = try #require(await new.save(in: library, at: now))
        let reel = try #require(try await library.store.reels().first)
        #expect(reel.replyLink?.absoluteString == "https://files.example.com/f/\(id).pdf" && reel.answers == .any)
        let paths = await server.calls.map(\.path)
        #expect(paths.count == 2 && Set(paths).count == 1)
        // A saved one without a reply, that gets the page's link later.
        let entry = try #require(ReelEntry.group([Reel(title: "x", videoPath: reel.videoPath)], []).first)
        let opened = NewReel(opening: entry, video: library.media.url(reel.videoPath)!, site: new.site)
        opened.linkText = "files.example.com"
        _ = try #require(await opened.save(in: library, at: now))
        #expect(try await library.store.reels().first { $0.id == entry.id }?.answers == .any)
      }
    }
  }
#endif
