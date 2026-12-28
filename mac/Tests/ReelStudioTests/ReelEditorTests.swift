#if DEBUG  // SampleVideo is not in release builds
  import AVKit
  import AppKit
  import Foundation
  import ReelStudioCore
  import SwiftUI
  import Testing

  @testable import ReelStudio

  @MainActor @Suite struct ReelEditorTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let now = Date.now

    /// A saved, complete reel with a real video, open in the editor.
    func with(
      wide: Bool = false, approved: Bool = false, _ body: @MainActor (ReelEditor, Library) async throws -> Void
    ) async throws {
      defer { try? FileManager.default.removeItem(at: directory) }
      let library = try Library(directory: directory.appending(path: "data"))
      let file = directory.appending(path: "v.mp4")
      try await SampleVideo.make(at: file, seconds: 4, width: wide ? 960 : 540, height: wide ? 540 : 960)
      let id = UUID()
      let reel = Reel(
        id: id, title: "ريل", videoPath: try await library.media.addVideo(file, to: id), caption: "كابشن",
        replyKeyword: "إضاءة", replyLink: URL(string: "https://example.com/a"))
      var entry = try await library.store.save(
        ReelDraft(reel: reel, platforms: [.instagram, .facebook], scheduledAt: now.addingTimeInterval(3600)), at: now)
      if approved { entry = try await library.store.approve(entry, at: now) }
      let editor = ReelEditor(entry, in: library)
      await editor.loadVideo()
      try await body(editor, library)
    }

    func stored(_ library: Library) async throws -> ReelEntry {
      let read = try await library.store.library(at: now)
      return try #require(ReelEntry.group(read.reels, read.posts).first)
    }

    func cover(_ red: CGFloat) throws -> URL {
      let image = NSImage(size: NSSize(width: 90, height: 160), flipped: false) {
        NSColor(red: red, green: 0, blue: 0, alpha: 1).setFill()
        $0.fill()
        return true
      }
      let file = directory.appending(path: "cover-\(red).tiff")
      try #require(image.tiffRepresentation).write(to: file)
      return file
    }

    @Test func typingFastSavesTheLastText() async throws {
      try await with { editor, library in
        for number in 1...50 { editor.draft.reel.caption = "نص \(number)" }
        #expect(await editor.finishSaving())
        let entry = try await stored(library)
        #expect(entry.reel.caption == "نص 50" && editor.entry == entry)
      }
    }

    @Test func quittingRightAfterTypingKeepsIt() async throws {
      try await with { editor, library in
        let model = AppModel { library }
        await model.load()
        model.leave = { await editor.finishSaving() }
        editor.draft.reel.title = "آخر حرف"
        #expect(await model.canQuit { _ in .cancel })
        let entry = try await stored(library)
        #expect(entry.reel.title == "آخر حرف")
      }
    }

    /// Closing the window and opening it again builds the page anew. Text that failed to save must still be there.
    @Test func theEditorOutlivesItsPage() async throws {
      try await with { editor, library in
        let model = AppModel { library }
        await model.load()
        let entry = try #require(model.entries.first)
        await model.show(.reel(entry.id))
        let first = model.editor(for: entry, in: library)
        first.draft.reel.caption = "لسه بكتب"
        #expect(model.editor(for: entry, in: library) === first)
        #expect(await first.finish())
        await model.show(.reels)
        await model.load()
        let again = model.editor(for: try #require(model.entries.first), in: library)
        #expect(again !== first && again.draft.reel.caption == "لسه بكتب")
      }
    }

    @Test func closingTheWindowKeepsTheAppOpen() {
      #expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(.shared) == false)
    }

    @Test func approvingSavesFirst() async throws {
      try await with { editor, library in
        editor.draft.reel.caption = "المتوافق عليه"
        await editor.approve(at: now)
        let entry = try await stored(library)
        #expect(entry.reel.caption == "المتوافق عليه" && entry.status == .scheduled)
        #expect(entry.posts.count == 2 && entry.posts.allSatisfy { $0.approvedAt != nil })
        #expect(editor.failure == nil)
      }
    }

    /// What is approved is what was on screen when the button was pressed.
    @Test func typingDuringTheApprovalChangesNothing() async throws {
      try await with { editor, library in
        await during({ editor.isWorking }, of: { await editor.approve(at: now) }) {
          editor.draft.reel.caption = "حرف متأخر"
          editor.linkText = "example.com/late"
          #expect(editor.draft == editor.entry.draft)  // refused at once, not later
        }
        #expect(await editor.finishSaving())
        let entry = try await stored(library)
        #expect(entry.status == .scheduled && entry.reel.caption == "كابشن")
        #expect(editor.entry == entry && editor.draft == entry.draft)
      }
    }

    /// The same, while the last edit is still being saved: the new text was never checked.
    @Test func typingWhileTheLastEditIsSavedIsNotApproved() async throws {
      try await with { editor, library in
        editor.draft.reel.caption = "آخر تعديل"
        await during({ editor.isWorking }, of: { await editor.approve(at: now) }) {
          editor.draft.reel.caption = String(repeating: "س", count: 3000)
        }
        #expect(await editor.finishSaving())
        let entry = try await stored(library)
        #expect(entry.posts.allSatisfy { $0.approvedAt == nil } && editor.failure != nil)
        #expect(editor.draft.reel.caption.count == 3000)  // and nothing typed is lost
      }
    }

    @Test func aMissingFileIsNotApproved() async throws {
      try await with { editor, library in
        await editor.chooseCover(try cover(0.2))
        try FileManager.default.removeItem(at: library.media.url(editor.entry.reel.coverPath!)!)
        await editor.approve(at: now)
        #expect(editor.entry.status == .draft && editor.failure != nil)
        await editor.chooseCover(try cover(0.9))
        try FileManager.default.removeItem(at: library.media.url(editor.entry.reel.videoPath)!)
        await editor.approve(at: now)
        #expect(editor.entry.status == .draft && editor.problems(at: now).contains(.noVideo))
      }
    }

    @Test func leavingWaitsForTheCover() async throws {
      try await with { editor, library in
        let image = try cover(0.4)
        await during({ editor.isWorking }, of: { await editor.chooseCover(image) }) {
          #expect(await editor.finish())
          #expect(editor.entry.reel.coverPath != nil && !editor.isWorking)
        }
        let entry = try await stored(library)
        #expect(entry.reel.coverPath != nil)
      }
    }

    @Test func anApprovedReelIsLocked() async throws {
      try await with(approved: true) { editor, library in
        #expect(editor.isLocked && editor.canUnlock)
        editor.draft.reel.caption = "حرف بالغلط"
        #expect(await editor.finishSaving())
        let entry = try await stored(library)
        #expect(entry.reel.caption == "كابشن" && entry.status == .scheduled)
        #expect(editor.draft.reel.caption == "كابشن")
      }
    }

    @Test func unlockingCancelsTheApproval() async throws {
      try await with(approved: true) { editor, library in
        await editor.unlock(at: now)
        #expect(!editor.isLocked)
        let entry = try await stored(library)
        #expect(entry.status == .awaitingApproval && entry.posts.allSatisfy { $0.approvedAt == nil })
      }
    }

    @Test func aPublishedReelCannotBeUnlocked() async throws {
      try await with(approved: true) { editor, library in
        for post in editor.entry.posts {
          for event in [PostEvent.start, .succeed] { try await library.store.apply(event, to: post.id, at: now) }
        }
        let published = ReelEditor(try await stored(library), in: library)
        #expect(published.isLocked && !published.canUnlock)
        #expect(await published.delete() == false && published.failure != nil)
        // A window that still shows the reel as scheduled is refused, and told.
        await editor.unlock(at: now)
        #expect(editor.failure != nil && editor.isLocked && !editor.canUnlock)
      }
    }

    @Test func blockedReelsCannotBeApproved() async throws {
      try await with { editor, library in
        editor.draft.platforms = []
        #expect(editor.problems(at: now).contains(.noPlatform) && !editor.canApprove(at: now))
        await editor.approve(at: now)
        editor.draft.platforms = [.instagram]
        editor.draft.scheduledAt = now.addingTimeInterval(-60)
        #expect(!editor.canApprove(at: now))
        await editor.approve(at: now)
        let entry = try await stored(library)
        #expect(entry.posts.allSatisfy { $0.approvedAt == nil })
      }
    }

    @Test func aWarningDoesNotBlock() async throws {
      try await with(wide: true) { editor, library in
        #expect(editor.problems(at: now) == [.notVertical] && editor.canApprove(at: now))
        await editor.approve(at: now)
        let entry = try await stored(library)
        #expect(entry.status == .scheduled)
      }
    }

    @Test func aChangeElsewhereRefreshesTheScreen() async throws {
      try await with { editor, library in
        var other = editor.entry.draft
        other.reel.caption = "من نافذة تانية"
        _ = try await library.store.save(other, at: now)
        await editor.approve(at: now)
        let entry = try await stored(library)
        #expect(entry.status == .draft)
        #expect(editor.draft.reel.caption == "من نافذة تانية" && editor.entry == entry)
        #expect(editor.failure == Failure.text(StoreError.changed))
        await editor.approve(at: now)
        let approved = try await stored(library)
        #expect(approved.status == .scheduled)
      }
    }

    @Test func aFailedSaveKeepsTheTextAndStopsLeaving() async throws {
      try await with { editor, library in
        let file = directory.appending(path: "data/reelstudio.sqlite")
        let good = try Data(contentsOf: file)
        try Data(repeating: 7, count: good.count).write(to: file)
        editor.draft.reel.caption = "مهم"
        #expect(await editor.finishSaving() == false)
        #expect(editor.draft.reel.caption == "مهم" && editor.failure != nil)
        await editor.approve(at: now)
        try good.write(to: file)
        #expect(await editor.finishSaving())
        #expect(editor.failure == nil)
        let entry = try await stored(library)
        #expect(entry.reel.caption == "مهم" && entry.status == .draft)
      }
    }

    @Test func aReelThatWasMissedWhileOpenSaysSo() async throws {
      try await with(approved: true) { editor, library in
        _ = try await library.store.library(at: now.addingTimeInterval(4 * 3600))
        await editor.refresh()
        #expect(editor.entry.status == .missed && !editor.isLocked)
        editor.draft.reel.caption = "بكتب"
        await editor.refresh()  // never over what is being typed
        #expect(editor.draft.reel.caption == "بكتب")
      }
    }

    @Test func aMissingVideoIsExplained() async throws {
      try await with { editor, library in
        try FileManager.default.removeItem(at: library.media.url(editor.entry.reel.videoPath)!)
        await editor.loadVideo()
        #expect(editor.problems(at: now) == [.noVideo] && !editor.canApprove(at: now))
      }
    }

    @Test func aNewCoverCancelsTheApproval() async throws {
      try await with { editor, library in
        await editor.chooseCover(try cover(0.2))
        let first = try #require(editor.entry.reel.coverPath)
        await editor.approve(at: now)
        await editor.chooseCover(try cover(0.9))  // locked: nothing happens
        #expect(editor.entry.reel.coverPath == first && editor.entry.status == .scheduled)
        // Even straight to the store, a second cover is a change.
        var draft = editor.entry.draft
        draft.reel.coverPath = try await library.media.setCover(cover(0.9), of: draft.reel.id)
        #expect(try await library.store.save(draft, at: now).status == .awaitingApproval)
      }
    }

    @Test func theOldCoverFileGoesAfterTheSave() async throws {
      try await with { editor, library in
        await editor.chooseCover(try cover(0.2))
        let first = library.media.url(try #require(editor.entry.reel.coverPath))!
        await editor.chooseCover(try cover(0.9))
        let second = library.media.url(try #require(editor.entry.reel.coverPath))!
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
      }
    }

    @Test func aHalfTypedLinkKeepsTheSavedOne() async throws {
      try await with { editor, library in
        editor.linkText = "example"
        #expect(editor.linkIsBad && !editor.canApprove(at: now))
        editor.draft.reel.caption = "تعديل تاني"
        #expect(await editor.finishSaving())
        let entry = try await stored(library)
        #expect(entry.reel.replyLink?.absoluteString == "https://example.com/a" && entry.reel.caption == "تعديل تاني")
        await editor.approve(at: now)
        #expect(editor.entry.status == .draft)
        editor.linkText = "example.com/b"
        #expect(!editor.linkIsBad && editor.canApprove(at: now))
      }
    }

    @Test func anEmptyLinkRemovesIt() async throws {
      try await with { editor, library in
        editor.linkText = " "
        #expect(!editor.linkIsBad)
        #expect(await editor.finishSaving())
        let entry = try await stored(library)
        #expect(entry.reel.replyLink == nil)
      }
    }

    /// It once ended the whole app, so it is really put in a window here.
    @Test func theVideoCanBeShown() async throws {
      try await with { editor, _ in
        let window = NSWindow(
          contentRect: NSRect(x: 0, y: 0, width: 300, height: 520), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let player = AVPlayer(url: try #require(editor.videoURL))
        let view = NSHostingView(rootView: ReelPlayer(video: editor.videoURL, picture: nil, player: player))
        window.contentView = view
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(200))
        @MainActor func shows(_ view: NSView) -> Bool {
          if view is AVPlayerView { return true }
          for child in view.subviews where shows(child) { return true }
          return false
        }
        #expect(shows(view))
      }
    }

    @Test func typingDuringTheDeleteDoesNotBringTheReelBack() async throws {
      try await with { editor, library in
        await during({ editor.isWorking }, of: { #expect(await editor.delete(discardFiles: { _ in })) }) {
          editor.draft.reel.caption = "حرف متأخر"
          #expect(editor.draft.reel.caption == "كابشن")  // refused at once, not later
        }
        _ = await editor.finishSaving()
        let reels = try await library.store.reels()
        #expect(reels.isEmpty)
      }
    }

    @Test func theCaptionFieldHasAName() async throws {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      defer { window.close() }
      let view = NSHostingView(rootView: LabeledField(title: "الكابشن", text: .constant("نص"), lines: 3))
      window.contentView = view
      window.orderBack(nil)
      try await Task.sleep(for: .milliseconds(100))
      func find(_ view: NSView) -> NSTextView? {
        (view as? NSTextView) ?? view.subviews.lazy.compactMap { find($0) }.first
      }
      #expect(try #require(find(view)).accessibilityLabel() == "الكابشن")
    }

    @Test func deletingRemovesTheReelAndNothingBringsItBack() async throws {
      try await with { editor, library in
        editor.draft.reel.caption = "قبل المسح"
        #expect(await editor.delete(discardFiles: { _ in }))
        editor.draft.reel.caption = "بعد المسح"
        #expect(await editor.finishSaving())
        let reels = try await library.store.reels()
        #expect(reels.isEmpty)
      }
    }
  }
#endif
