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
      new.choose(pdf: pdf)
      #expect(new.file?.name == "wan.pdf" && !new.isUntouched)
      let id = new.file?.file.id
      new.file?.file.title = "اسم"
      new.choose(pdf: pdf)
      #expect(new.file?.file.title == "اسم" && new.file?.file.id != id)
      new.choose(pdf: folder.appending(path: "nothing.pdf"))
      #expect(new.file != nil && new.failure == SiteProblem.gone.text, "a bad file does not take the good one away")
    }
  }

  @Test func aWordChoosesWhatIsAnswered() {
    var draft = ReelDraft(reel: Reel(title: "", videoPath: ""), platforms: [])
    draft.reel.answers = .any
    draft.keywordChanged(from: nil, to: "w")
    #expect(draft.reel.answers == .word)
    draft.reel.answers = .similar
    draft.keywordChanged(from: "w", to: "wa")
    #expect(draft.reel.answers == .similar)
    draft.keywordChanged(from: "wa", to: nil)
    #expect(draft.reel.answers == .similar, "chosen by hand")
    draft.reel.answers = .word
    draft.keywordChanged(from: "wa", to: " ")
    #expect(draft.reel.answers == .any)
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
      #expect(await told().count == 2, "the reel is gone, its file is left alone")
      // One that was put there from elsewhere.
      reel.replyLink = URL(string: "https://files.example.com/f/fwanfree2k026.pdf")
      await site.follow([entry(.scheduled)])
      #expect(await told().count == 2)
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
        new.choose(pdf: pdf)
        let id = try #require(new.file?.file.id)
        #expect(await new.save(in: library, at: now) == nil && new.failure == SiteProblem.noAnswer.text && new.file != nil)
        #expect(try await library.store.reels().isEmpty)
        _ = try #require(await new.save(in: library, at: now))
        let reel = try #require(try await library.store.reels().first)
        #expect(reel.replyLink?.absoluteString == "https://files.example.com/f/\(id).pdf" && reel.answers == .any)
        let paths = await server.calls.map(\.path)
        #expect(paths.count == 2 && Set(paths).count == 1)
      }
    }
  }
#endif
