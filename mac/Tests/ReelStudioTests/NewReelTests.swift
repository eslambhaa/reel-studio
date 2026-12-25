#if DEBUG  // SampleVideo is not in release builds
  import Foundation
  import ReelStudioCore
  import Testing

  @testable import ReelStudio

  @MainActor @Suite struct NewReelTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func with(_ body: (Library, URL) async throws -> Void) async throws {
      defer { try? FileManager.default.removeItem(at: directory) }
      let library = try Library(directory: directory.appending(path: "data"))
      let file = directory.appending(path: "3 أخطاء في الإضاءة.mp4")
      try await SampleVideo.make(at: file, seconds: 4, width: 90, height: 160)
      try await body(library, file)
    }

    @Test func savingNeedsOnlyAVideo() async throws {
      try await with { library, file in
        let new = NewReel()
        #expect(await new.save(in: library, at: now) == nil)
        #expect(try await library.store.reels().isEmpty)
        await new.choose(file, in: library.media)
        #expect(new.info?.height == 160 && new.failure == nil)
        let id = try #require(await new.save(in: library, at: now))
        let entry = try #require(try await library.store.library(at: now).reels.first)
        #expect(entry.id == id && entry.createdAt == now)
        #expect(FileManager.default.fileExists(atPath: library.media.url(entry.videoPath)!.path))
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
        try await SampleVideo.make(at: other, seconds: 5, width: 90, height: 160)
        let new = NewReel()
        await new.choose(file, in: library.media)
        let choosing = Task { await new.choose(other, in: library.media) }
        while !new.isChoosing { await Task.yield() }
        #expect(await new.save(in: library, at: now) == nil)
        await choosing.value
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
        let saving = Task { await model.saveNewReel(thenReview: false) }
        while !new.isSaving { await Task.yield() }
        #expect(await model.canQuit { _ in .cancel })
        await saving.value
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
