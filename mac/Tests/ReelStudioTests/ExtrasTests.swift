import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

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
      #expect(!plain.answersAll && !plain.sharesStory && !CarouselForm(defaults: defaults).draft.reel.answersAll)
      for extra in Extra.allCases { defaults.set(true, forKey: extra.key) }
      let reel = NewReel(defaults: defaults).draft.reel
      #expect(reel.answersAll && reel.sharesStory && CarouselForm(defaults: defaults).draft.reel.answersAll)
      #expect(NewReel(defaults: defaults).isUntouched, "a switch in the settings is not something typed")
    }
  }

  @Test func aRuleForEveryCommentNeedsNoWord() {
    var form = RuleForm()
    (form.post, form.link) = (("179", "ريل"), "example.com/a")
    #expect(form.rule == nil)
    form.answersAll = true
    #expect(form.rule?.answersAll == true && form.rule?.name == "أي كومنت")
    form.keyword = "دليل"
    #expect(form.rule?.name == "«دليل» وأي كومنت")
  }

  @Test func whatFailedAfterTheReelIsSaid() {
    #expect(Post.extraText("comment")?.contains("كومنت") == true && Post.extraText("comment")?.contains("الاستوري") == false)
    #expect(Post.extraText("comment story")?.contains("الاستوري") == true)
    #expect(Post.extraText("9007") == nil)
    let unsure = Post.extraText("story?")
    #expect(unsure?.contains("مش متأكدين") == true && unsure?.contains("بإيدك") == false, "doing it again would show it twice")
    #expect(Post.extraText("comment story?")?.contains("بإيدك") == true && Post.extraText("comment story?")?.contains("مش متأكدين") == true)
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
