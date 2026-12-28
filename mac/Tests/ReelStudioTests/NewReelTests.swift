#if DEBUG  // SampleVideo is not in release builds
  import Foundation
  import ReelStudioCore
  import Testing

  @testable import ReelStudio

  @MainActor @Suite struct NewReelTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func with(_ body: @MainActor (Library, URL) async throws -> Void) async throws {
      defer { try? FileManager.default.removeItem(at: directory) }
      let library = try Library(directory: directory.appending(path: "data"))
      let file = directory.appending(path: "3 أخطاء في الإضاءة.mp4")
      try await SampleVideo.make(at: file, seconds: 4, width: 540, height: 960)
      try await body(library, file)
    }

    @Test func savingNeedsOnlyAVideo() async throws {
      try await with { library, file in
        let new = NewReel()
        #expect(await new.save(in: library, at: now) == nil)
        #expect(try await library.store.reels().isEmpty)
        await new.choose(file, in: library.media)
        #expect(new.info?.height == 960 && new.failure == nil)
        let id = try #require(await new.save(in: library, at: now))
        let entry = try #require(try await library.store.library(at: now).reels.first)
        #expect(entry.id == id && entry.createdAt == now)
        #expect(FileManager.default.fileExists(atPath: library.media.url(entry.videoPath)!.path))
      }
    }

    /// Only when it is turned on, and never over something typed.
    @Test func theFilesBesideTheVideoFillWhatIsEmpty() async throws {
      try await with { library, file in
        let suite = "reelstudio-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.discard(suite) }
        let folder = file.deletingLastPathComponent()
        try Data("من الملف".utf8).write(to: folder.appending(path: "caption.txt"))
        try Data("عنوان يوتيوب\nالوصف".utf8).write(to: folder.appending(path: "youtube.txt"))
        let plain = NewReel(defaults: defaults)
        await plain.choose(file, in: library.media)
        #expect(plain.draft.reel.caption.isEmpty && plain.found == nil)
        defaults.set(true, forKey: Extra.folder.key)
        let new = NewReel(defaults: defaults)
        await new.choose(file, in: library.media)
        #expect(new.draft.reel.caption == "من الملف" && new.draft.reel.title == "عنوان يوتيوب" && new.draft.reel.captions == [.youtube: "الوصف"])
        #expect(new.found?.contains("الكابشن") == true)
        let typed = NewReel(defaults: defaults)
        typed.draft.reel.caption = "بإيدي"
        await typed.choose(file, in: library.media)
        #expect(typed.draft.reel.caption == "بإيدي")
        // The wrong video was picked first.
        let elsewhere = folder.appending(path: "other")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let right = elsewhere.appending(path: "right.mov")
        try FileManager.default.copyItem(at: file, to: right)
        await new.choose(right, in: library.media)
        #expect(new.draft.reel.caption.isEmpty && new.draft.reel.captions.isEmpty && new.draft.reel.title == "right" && new.found == nil)
        await typed.choose(right, in: library.media)
        #expect(typed.draft.reel.caption == "بإيدي")
        // Many beside the same files.
        let second = folder.appending(path: "second.mov")
        try FileManager.default.copyItem(at: file, to: second)
        let batch = BatchForm()
        await batch.add([file, second, right], in: library.media, defaults: defaults)
        #expect(batch.items.count == 3 && batch.items.allSatisfy { $0.draft.reel.caption.isEmpty && $0.found == nil })
      }
    }

    /// One step back from the review. The video can still be another one.
    @Test func anOpenedReelIsChangedAndNotDoubled() async throws {
      try await with { library, file in
        let new = NewReel()
        await new.choose(file, in: library.media)
        let id = try #require(await new.save(in: library, at: now))
        var draft = try #require(ReelEntry.group(try await library.store.reels(), try await library.store.posts()).first).draft
        draft.reel.caption = "الكابشن"
        draft.reel.captions = [.facebook: "لفيسبوك"]
        let entry = try await library.store.save(draft, at: now)
        let opened = NewReel(opening: entry, video: library.media.url(entry.reel.videoPath)!)
        await opened.look()
        #expect(opened.info?.height == 960 && opened.isOpened)
        opened.draft.reel.replyKeyword = "دليل"
        opened.linkText = "example.com/file"
        #expect(await opened.save(in: library, at: now.addingTimeInterval(60)) == id)
        var reel = try #require(try await library.store.reels().first)
        #expect(reel.caption == "الكابشن" && reel.captions == [.facebook: "لفيسبوك"] && reel.replyKeyword == "دليل" && reel.createdAt == now)
        let other = directory.appending(path: "تاني.mp4")
        try await SampleVideo.make(at: other, seconds: 5, width: 540, height: 960)
        await opened.choose(other, in: library.media)
        #expect(opened.draft.reel.title == reel.title, "it has a name already")
        #expect(await opened.save(in: library, at: now) == id)
        let reels = try await library.store.reels()
        reel = try #require(reels.first)
        #expect(reels.count == 1)
        #expect(try Data(contentsOf: library.media.url(reel.videoPath)!) == Data(contentsOf: other))
        #expect(reel.videoPath != entry.reel.videoPath, "what was sent of the old one does not fit any more")
        #expect(!library.media.isThere(entry.reel.videoPath))
      }
    }

    @Test func theTitleComesFromTheFile() async throws {
      try await with { library, file in
        let new = NewReel()
        await new.choose(file, in: library.media)
        #expect(new.draft.reel.title == "3 أخطاء في الإضاءة")
      }
    }

    @Test func aFailedCopyKeepsWhatWasTyped() async throws {
      try await with { library, file in
        let new = NewReel()
        await new.choose(file, in: library.media)
        new.draft.reel.replyKeyword = "إضاءة"
        new.linkText = "example.com/file"
        try FileManager.default.removeItem(at: file)
        #expect(await new.save(in: library, at: now) == nil)
        #expect(new.failure != nil && !new.isSaving)
        #expect(new.draft.reel.replyKeyword == "إضاءة" && new.linkText == "example.com/file")
        #expect(try await library.store.reels().isEmpty)
      }
    }

    @Test func aFailedDatabaseSaveRemovesTheCopy() async throws {
      try await with { library, file in
        let new = NewReel()
        await new.choose(file, in: library.media)
        let data = directory.appending(path: "data")
        let locked = Library(store: try await brokenStore(), media: library.media)
        #expect(await new.save(in: locked, at: now) == nil)
        #expect(new.failure != nil)
        let media = data.appending(path: "media").path
        let left = (try? FileManager.default.contentsOfDirectory(atPath: media)) ?? []
        #expect(left.filter { !$0.hasPrefix(".") }.isEmpty)
      }
    }

    /// Damaged after it was opened, so every save fails.
    func brokenStore() async throws -> ReelStore {
      let folder = directory.appending(path: "broken")
      let store = try ReelStore(directory: folder)
      let file = folder.appending(path: "reelstudio.sqlite")
      let size = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
      try Data(repeating: 7, count: size).write(to: file)
      return store
    }

    @Test func aBadLinkIsNotSavedSilently() async throws {
      try await with { library, file in
        let new = NewReel()
        await new.choose(file, in: library.media)
        new.linkText = "مش رابط"
        #expect(await new.save(in: library, at: now) == nil)
        #expect(new.failure?.contains("الرابط") == true)
        new.linkText = "  "
        #expect(await new.save(in: library, at: now) != nil)
      }
    }

    @Test func savingTwiceQuicklyMakesOneReel() async throws {
      try await with { library, file in
        let new = NewReel()
        await new.choose(file, in: library.media)
        async let first = new.save(in: library, at: now)
        async let second = new.save(in: library, at: now)
        let made = await [first, second].compactMap(\.self)
        #expect(made.count == 1)
        let saved = try await library.store.reels()
        #expect(saved.count == 1)
      }
    }

    /// Photos hands over a file that is gone as soon as the drop ends.
    @Test func aDroppedFileSurvivesItsSource() async throws {
      try await with { library, file in
        let staged = try library.media.stage(file)
        try FileManager.default.removeItem(at: file)
        let new = NewReel()
        await new.choose(staged, in: library.media)
        #expect(new.draft.reel.title == "3 أخطاء في الإضاءة")
        #expect(await new.save(in: library, at: now) != nil)
        #expect(!FileManager.default.fileExists(atPath: staged.path))
      }
    }

    @Test func incomingFilesAreCleaned() async throws {
      try await with { library, file in
        let (first, second) = (try library.media.stage(file), try library.media.stage(file))
        let new = NewReel()
        await new.choose(first, in: library.media)
        await new.choose(second, in: library.media)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        await new.choose(file, in: library.media)
        #expect(FileManager.default.fileExists(atPath: file.path))  // never touch the user's own file
        _ = try library.media.stage(file)
        _ = try Library(directory: directory.appending(path: "data"))
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "data/media/.incoming").path))
      }
    }

    @Test func aFileThatIsNotAVideoKeepsTheOldOne() async throws {
      try await with { library, file in
        let text = directory.appending(path: "ملاحظات.mp4")
        try Data("x".utf8).write(to: text)
        let new = NewReel()
        await new.choose(file, in: library.media)
        await new.choose(text, in: library.media)
        #expect(new.video == file && new.failure != nil)
      }
    }

    @Test func newReelsUseTheDefaults() throws {
      let name = "reelstudio-\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: name))
      defer { UserDefaults.discard(name) }
      #expect(NewReel(defaults: defaults).draft.platforms == [.instagram, .facebook])
      #expect(NewReel(defaults: defaults).draft.reel.followersOnly)
      defaults.set(false, forKey: "newReel.facebook")
      defaults.set(true, forKey: "newReel.youtube")
      defaults.set(false, forKey: "newReel.followersOnly")
      let new = NewReel(defaults: defaults)
      #expect(new.draft.platforms == [.instagram, .youtube] && !new.draft.reel.followersOnly)
    }

    @Test func savingWaitsForTheVideoThatWasJustChosen() async throws {
      try await with { library, file in
        let other = directory.appending(path: "التاني.mp4")
        try await SampleVideo.make(at: other, seconds: 5, width: 540, height: 960)
        let new = NewReel()
        await new.choose(file, in: library.media)
        await during({ new.isChoosing }, of: { await new.choose(other, in: library.media) }) {
          #expect(await new.save(in: library, at: now) == nil)
        }
        #expect(!new.isChoosing && new.video == other && new.draft.reel.title == "التاني")
        #expect(await new.save(in: library, at: now) != nil)
      }
    }

    @Test func quittingAsksAboutTypedTextWithoutAVideo() async throws {
      try await with { library, _ in
        let model = AppModel { library }
        await model.load()
        model.newReel.linkText = "example.com"
        var asked: [QuitQuestion] = []
        #expect(
          await model.canQuit {
            asked.append($0)
            return .cancel
          } == false)
        #expect(asked == [.unfinishedReel])
        #expect(await model.canQuit { _ in .discard })
      }
    }

    @Test func quittingDuringTheCopyWaitsForIt() async throws {
      try await with { library, file in
        let model = AppModel { library }
        await model.load()
        await model.newReel.choose(file, in: library.media)
        let new = model.newReel
        await during({ new.isSaving }, of: { await model.saveNewReel(thenReview: false) }) {
          #expect(await model.canQuit { _ in .cancel })
        }
        let saved = try await library.store.reels()
        #expect(saved.count == 1)
      }
    }

    @Test func thePickerOpensOnTheSavedTime() {
      let soon = now.addingTimeInterval(60)
      #expect(TimeField.start(saved: soon, now: now) == soon)
      #expect(TimeField.start(saved: now.addingTimeInterval(-60), now: now) > now)
      #expect(TimeField.start(saved: nil, now: now) > now)
    }

    @Test func savingFromTheScreenOpensTheReel() async throws {
      try await with { library, file in
        let model = AppModel { library }
        await model.load()
        await model.show(.newReel)
        await model.newReel.choose(file, in: library.media)
        await model.saveNewReel(thenReview: true)
        let id = try #require(model.entries.first?.id)
        #expect(model.screen == .reel(id) && model.newReel.video == nil)
        #expect(model.entries.first?.status == .awaitingApproval)
        await model.show(.newReel)
        await model.newReel.choose(file, in: library.media)
        await model.saveNewReel(thenReview: false)
        #expect(model.screen == .reels)  // where the draft can be seen
        #expect(Set(model.entries.map(\.status)) == [.awaitingApproval, .draft])
      }
    }

    @Test func quittingOffersToKeepTheNewReel() async throws {
      try await with { library, file in
        let model = AppModel { library }
        await model.load()
        await model.newReel.choose(file, in: library.media)
        #expect(await model.canQuit { _ in .cancel } == false)
        var asked: [QuitQuestion] = []
        #expect(
          await model.canQuit {
            asked.append($0)
            return .save
          })
        #expect(asked == [.unsavedReel])
        let saved = try await library.store.reels()
        #expect(saved.count == 1)
      }
    }
  }
#endif

/// Needs videos, so it runs on GitHub.
@MainActor @Suite(.serialized) struct NewReelBatchTests {
  @Test func manyBecomeReelsOfTheirOwnAndAreApprovedByName() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = AppModel { try Library(directory: directory) }
    await model.load()
    let library = try #require(model.library)
    var files: [URL] = []
    for name in ["2.mp4", "1.mp4", "10.mp4"] {
      let file = directory.appending(path: name)
      try await SampleVideo.make(at: file, seconds: 4, width: 540, height: 960)
      files.append(file)
    }
    let text = directory.appending(path: "notes.mp4")
    try Data("x".utf8).write(to: text)
    await model.batch.add(files + [text], in: library.media)
    #expect(model.batch.items.map(\.draft.reel.title) == ["1", "2", "10"] && model.batch.refused == ["notes.mp4"])
    model.batch.move(model.batch.items[2], by: -1)
    (model.batch.start, model.batch.everyDays, model.batch.shared.reel.caption) = (.now.addingTimeInterval(7200), 2, "للكل")
    model.batch.shared.platforms = [.instagram]
    await model.saveBatch()
    let ready = model.entries.sorted { $0.draft.scheduledAt! < $1.draft.scheduledAt! }
    #expect(ready.map(\.reel.title) == ["1", "10", "2"] && ready.allSatisfy { $0.status == .awaitingApproval && $0.reel.caption == "للكل" })
    #expect(model.screen == .reels && model.batch.isUntouched)
    // One lost its video: it is named, and the others go on.
    try FileManager.default.removeItem(at: try #require(library.media.url(ready[1].reel.videoPath)))
    let left = await model.approveAll(ready)
    #expect(left.count == 1 && left[0].contains("«10»"))
    #expect(model.entries.filter { $0.status == .scheduled }.count == 2)
  }
}
