import AppKit
import ReelStudioCore
import Testing

@testable import ReelStudio

/// The button that goes one step back, for something that was forgotten.
@MainActor @Suite struct BackTests {
  private func withPictures(_ body: (AppModel, Library, [URL]) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = try Library(directory: directory.appending(path: "data"))
    var files: [URL] = []
    for name in ["ج", "أ", "ب"] {
      let picture = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let file = directory.appending(path: "\(name).png")
      try #require(picture.representation(using: .png, properties: [:])).write(to: file)
      files.append(file)
    }
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    let model = AppModel(replies: Replies(secrets: secrets, http: FakeHTTP { _, _ in .offline }.http, script: { nil }, pause: {})) { library }
    await model.load()
    try await body(model, library, files)
  }

  private func review(_ model: AppModel, _ files: [URL]) async throws -> UUID {
    await model.show(.carousel)
    model.carousel.add(files)
    model.carousel.draft.reel.caption = "الكلام"
    model.carousel.linkText = "example.com/file"
    model.carousel.draft.reel.replyKeyword = "دليل"
    await model.saveCarousel()
    guard case .reel(let id) = model.screen else { throw StoreError.changed }
    return id
  }

  @Test func theReviewGoesBackToTheFormWithEverything() async throws {
    try await withPictures { model, library, files in
      let id = try await review(model, Array(files.prefix(2)))
      let before = try #require(try await library.store.reels().first)
      await model.goBack()
      #expect(model.screen == .carousel)
      #expect(model.carousel.images.count == 2 && model.carousel.draft.reel.caption == "الكلام" && model.carousel.linkText == "https://example.com/file")
      model.carousel.add([files[2]])
      model.carousel.move(model.carousel.images[0], by: 1)
      await model.saveCarousel()
      #expect(model.screen == .reel(id))
      let reels = try await library.store.reels()
      #expect(reels.count == 1 && reels[0].slides.count == 3, "the same one, not a second")
      #expect(Array(reels[0].slides.prefix(2)) == before.slides.reversed(), "pictures that were there are not made again")
      #expect(try await library.store.posts().map(\.status) == [.awaitingApproval])
    }
  }

  /// Going elsewhere from the opened form keeps what was changed in it, as the reel's own page does.
  @Test func leavingTheOpenedFormSavesIt() async throws {
    try await withPictures { model, library, files in
      _ = try await review(model, files)
      await model.goBack()
      model.carousel.draft.reel.caption = "كلام تاني"
      model.carousel.linkText = "مش رابط"
      await model.show(.home)
      #expect(model.screen == .carousel && model.carousel.failure != nil, "it cannot be saved, so it stays")
      model.carousel.linkText = "example.com/file"
      await model.show(.home)
      #expect(model.screen == .home && model.carousel.isUntouched)
      #expect(try await library.store.reels().map(\.caption) == ["كلام تاني"])
    }
  }

  /// Only a look elsewhere: a reel on its way is not stopped by it.
  @Test func anApprovedOneIsLeftAlone() async throws {
    try await withPictures { model, library, files in
      let id = try await review(model, files)
      let entry = try #require(model.entries.first { $0.id == id })
      _ = try await library.store.approveNow(entry, at: .now)
      await model.load()
      await model.goBack()
      #expect(model.screen == .reels && model.carousel.isUntouched)
      #expect(try await library.store.posts().map(\.status) == [.scheduled])
    }
  }

  @Test func elsewhereItGoesToThePageBefore() async throws {
    try await withPictures { model, _, files in
      let id = try await review(model, files)
      for page in [Screen.home, .reels, .stats] {
        await model.show(page)
        await model.show(.reel(id))
        await model.goBack()
        #expect(model.screen == page)
        await model.show(.newReel)
        await model.goBack()
        #expect(model.screen == page)
      }
    }
  }
}

/// The panel lists what was picked in an order of its own.
@Test func filesKeepTheOrderTheyWerePickedIn() {
  let (a, b, c) = (URL(filePath: "/a"), URL(filePath: "/b"), URL(filePath: "/c"))
  var picked = PickOrder()
  picked.update([c])
  picked.update([a, c])
  picked.update([a, b, c])
  #expect(picked.files == [c, a, b])
  picked.update([b, c])
  picked.update([a, b, c])
  #expect(picked.files == [c, b, a], "picked again, it is the last")
  picked.update([a, b])
  #expect(picked.files == [b, a])
}
