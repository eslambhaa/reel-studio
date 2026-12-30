import Foundation
import Testing

@testable import ReelStudio
@testable import ReelStudioCore

/// Everything here is off until the user turns it on.
@MainActor @Suite struct ExtrasTests {
  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "reelstudio-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { UserDefaults.discard(suite) }
    try body(defaults)
  }

  @Test func newReelsStartWithWhatIsOnInTheSettings() throws {
    try withDefaults { defaults in
      #expect(Extra.allCases.allSatisfy { !$0.isOn(defaults) })
      let plain = NewReel(defaults: defaults).draft.reel
      #expect(plain.answers == .word && CarouselForm(defaults: defaults).draft.reel.answers == .word)
      for extra in Extra.allCases { defaults.set(true, forKey: extra.key) }
      let reel = NewReel(defaults: defaults).draft.reel
      #expect(reel.answers == .word, "chosen for each reel, beside its word")
      #expect(NewReel(defaults: defaults).isUntouched, "a switch in the settings is not something typed")
    }
  }

  @Test func aRuleForEveryCommentNeedsNoWord() {
    var form = RuleForm()
    (form.post, form.link) = (("179", "ريل"), "example.com/a")
    #expect(form.rule == nil)
    form.answers = .similar
    #expect(form.rule == nil, "like what?")
    form.answers = .any
    #expect(form.rule?.answersAll == true && form.rule?.name == "أي كومنت")
    form.keyword = "دليل"
    #expect(form.rule?.name == "«دليل» وأي كومنت")
    form.answers = .similar
    #expect(form.rule?.answers == .similar && form.rule?.name == "«دليل» وشبهها")
  }

  @Test func whatFailedAfterTheReelIsSaid() {
    #expect(Post.extraText("comment")?.contains("بإيدك") == true)
    #expect(Post.extraText("comment?")?.contains("بإيدك") == false, "writing it again would show it twice")
    #expect(Post.extraText("9007") == nil)
  }

  @Test func aReelThatIsOutIsRememberedForTheStoryUntilItIsShared() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let suite = "reelstudio-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: directory)
      UserDefaults.discard(suite)
    }
    let library = try Library(directory: directory)
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    let replies = { Replies(secrets: secrets, http: FakeHTTP { _, _ in .offline }.http, script: { nil }, pause: {}) }
    let now = Date.now
    var ids: [Platform: UUID] = [:]
    for platform in [Platform.instagram, .tiktok] {
      let draft = try await library.store.save(ReelDraft(reel: Reel(title: "ر", videoPath: "v"), platforms: [platform], scheduledAt: now.addingTimeInterval(60)), at: now)
      ids[platform] = draft.id
      try await library.store.outForTests(draft.posts[0].id, at: now)
    }
    let model = AppModel(replies: replies(), defaults: defaults) { library }
    await model.load(at: now)
    #expect(model.storiesToShare.isEmpty, "off until it is turned on")
    defaults.set(true, forKey: Extra.story.key)
    let id = try #require(ids[.instagram])
    #expect(model.storiesToShare.map(\.id) == [id])
    await model.load(at: now.addingTimeInterval(90_000))
    #expect(model.storiesToShare.isEmpty, "a day later it is old")
    await model.load(at: now)
    await model.finishStory(id)
    #expect(model.storiesToShare.isEmpty)
    let again = AppModel(replies: replies(), defaults: defaults) { library }
    await again.load(at: now)
    #expect(again.storiesToShare.isEmpty)
  }

  @Test func everySwitchSaysWhatPeopleWillSee() {
    #expect(Extra.allCases.allSatisfy { $0.title.first?.isASCII == false && $0.detail.first?.isASCII == false })
    #expect(Set(Extra.allCases.map(\.title)).count == Extra.allCases.count)
  }

  @Test func whatIsBesideTheVideoIsRead() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let video = folder.appending(path: "final.mp4")
    #expect(VideoFolder(beside: video) == VideoFolder(beside: folder.appending(path: "x.mp4")))
    #expect(VideoFolder(beside: video).title == nil && VideoFolder(beside: video).cover == nil)
    try Data("  الكابشن\n#وسم\n".utf8).write(to: folder.appending(path: "caption.txt"))
    try Data("العنوان\n\nالوصف\nسطر تاني\n".utf8).write(to: folder.appending(path: "youtube.txt"))
    try Data("x".utf8).write(to: folder.appending(path: "cover.png"))
    let found = VideoFolder(beside: video)
    #expect(found.caption == "الكابشن\n#وسم" && found.title == "العنوان" && found.youTubeCaption == "الوصف\nسطر تاني")
    #expect(found.cover?.lastPathComponent == "cover.png")
    try Data("العنوان\r\nالوصف\r\n".utf8).write(to: folder.appending(path: "youtube.txt"))
    #expect(VideoFolder(beside: video).title == "العنوان" && VideoFolder(beside: video).youTubeCaption == "الوصف")
    try Data(count: 60_000).write(to: folder.appending(path: "caption.txt"))
    #expect(VideoFolder(beside: video).caption == nil, "not a caption")
  }
}

extension ReelStore {
  fileprivate func outForTests(_ post: UUID, at now: Date) throws {
    try database.run("UPDATE posts SET status = 'published', published_at = ? WHERE id = ?", [.text(StoredDate.text(now)), .text(post.uuidString)])
  }
}
