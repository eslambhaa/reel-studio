import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct AppModelTests {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")

  func addApproved(_ reel: Reel, to store: ReelStore, due: Date) async throws {
    let entry = try await store.save(ReelDraft(reel: reel, platforms: [.instagram], scheduledAt: due), at: .now)
    for event in [PostEvent.submit, .approve] { try await store.apply(event, to: entry.posts[0].id, at: .now) }
  }

  @Test func startsOnHomeWithNothing() async throws {
    let model = AppModel { [directory] in try Library(directory: directory) }
    await model.load()
    #expect(model.screen == .home)
    #expect(model.reels.isEmpty && model.problem == nil && model.isLoaded)
    try FileManager.default.removeItem(at: directory)
  }

  @Test(arguments: [
    (DatabaseError.damaged, AppProblem.damagedData), (.newerVersion(9), .newerData), (.failed("x"), .cannotOpen),
  ]) func explainsWhyDataCannotOpen(error: DatabaseError, problem: AppProblem) async {
    let model = AppModel { throw error }
    await model.load()
    #expect(model.problem == problem)
  }

  @Test func loadingMarksLatePosts() async throws {
    let library = try Library(directory: directory)
    let store = library.store
    let reel = Reel(title: "ريل", videoPath: "/v.mp4")
    try await addApproved(reel, to: store, due: .now.addingTimeInterval(-3 * 3600))
    let model = AppModel { library }
    await model.load()
    #expect(model.reels == [reel])
    #expect(model.posts.map(\.status) == [.missed])
    try FileManager.default.removeItem(at: directory)
  }

  @Test func aPostThatGetsLateWhileTheAppIsOpenMovesToNeedsYou() async throws {
    let library = try Library(directory: directory)
    let store = library.store
    let reel = Reel(title: "ريل", videoPath: "/v.mp4")
    try await addApproved(reel, to: store, due: .now.addingTimeInterval(60))
    let model = AppModel { library }
    await model.load()
    #expect(HomeSummary(reels: model.reels, posts: model.posts, now: model.now).upcoming.count == 1)
    let wake = Date.now.addingTimeInterval(5 * 3600)
    await model.load(at: wake)
    let summary = HomeSummary(reels: model.reels, posts: model.posts, now: model.now)
    #expect(summary.upcoming.isEmpty && summary.needsYou.count == 1)
    #expect(model.now == wake)
    try FileManager.default.removeItem(at: directory)
  }

  @Test func demoNeverUsesTheRealFolder() throws {
    let real = try AppInfo.dataDirectory()
    #expect(try AppModel.dataDirectory(environment: [:]) == real)
    let demo = try AppModel.dataDirectory(environment: ["REELSTUDIO_DEMO": "1"])
    #if DEBUG
      #expect(!demo.path.hasPrefix(real.path))
      #expect(demo.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    #else
      #expect(demo == real)  // the customer's app has no demo
    #endif
  }

  /// Replies and analytics appear when they work, not before.
  @Test func onlyWorkingScreensAreShown() {
    #expect(Screen.tabs == [.home, .reels, .replies, .stats, .accounts, .settings])
    #expect(Screen.newReel.tab == .reels && Screen.reel(UUID()).tab == .reels)
  }

  @Test func openingDoesNotBlockTheWindow() async throws {
    let gate = AsyncStream<Void>.makeStream()
    let model = AppModel { [directory] in
      #expect(pthread_main_np() == 0)
      for await _ in gate.stream { break }
      return try Library(directory: directory)
    }
    let load = Task { await model.load() }
    try await Task.sleep(for: .milliseconds(50))
    #expect(!model.isLoaded)  // and this line ran, so the main thread is free
    gate.continuation.yield()
    await load.value
    #expect(model.isLoaded && model.problem == nil)
    try FileManager.default.removeItem(at: directory)
  }

  @Test func twoLoadsOpenOnce() async throws {
    let opened = Counter()
    let model = AppModel { [directory] in
      await opened.add()
      try await Task.sleep(for: .milliseconds(50))
      return try Library(directory: directory)
    }
    async let first: Void = model.load()
    async let second: Void = model.load()
    _ = await (first, second)
    #expect(await opened.count == 1)
    try FileManager.default.removeItem(at: directory)
  }

  @Test func aFailedOpenIsTriedAgain() async throws {
    let opened = Counter()
    let model = AppModel { [directory] in
      await opened.add()
      if await opened.count == 1 { throw DatabaseError.failed("busy") }
      return try Library(directory: directory)
    }
    await model.load()
    #expect(model.problem == .cannotOpen)
    await model.load()
    #expect(model.problem == nil)
    try FileManager.default.removeItem(at: directory)
  }

  /// The page may hold text that could not be saved. An error page in its place would lose it.
  @Test func aFailedRefreshKeepsThePage() async throws {
    let library = try Library(directory: directory)
    let reel = Reel(title: "ريل", videoPath: "media/x/v.mp4")
    _ = try await library.store.save(ReelDraft(reel: reel, platforms: [.instagram]), at: .now)
    let model = AppModel { library }
    await model.load()
    await model.show(.reel(reel.id))
    let file = directory.appending(path: "reelstudio.sqlite")
    let good = try Data(contentsOf: file)
    try Data(repeating: 7, count: good.count).write(to: file)
    await model.load()
    #expect(model.problem == nil && model.isStale)
    #expect(model.screen == .reel(reel.id) && model.entries.count == 1)
    try good.write(to: file)
    await model.load()
    #expect(!model.isStale)
    try FileManager.default.removeItem(at: directory)
  }

  @Test func aDeletedReelReturnsToTheList() async throws {
    let library = try Library(directory: directory)
    let reel = Reel(title: "ريل", videoPath: "media/x/v.mp4")
    _ = try await library.store.save(ReelDraft(reel: reel, platforms: [.instagram]), at: .now)
    let model = AppModel { library }
    await model.load()
    await model.show(.reel(reel.id))
    #expect(model.screen == .reel(reel.id))
    try await library.store.delete(reel.id)
    await model.load()
    #expect(model.screen == .reels)
    try FileManager.default.removeItem(at: directory)
  }

  @Test func leavingWaitsForTheSave() async {
    let model = AppModel { throw CancellationError() }
    var saves = 0
    model.leave = {
      saves += 1
      return saves > 1
    }
    await model.show(.settings)
    #expect(model.screen == .home)  // the save failed: stay, so nothing typed is lost
    await model.show(.settings)
    #expect(model.screen == .settings && model.leave == nil && saves == 2)
  }

  @Test func quittingAsksBeforeLosingWork() async throws {
    let library = try Library(directory: directory)
    let model = AppModel { library }
    await model.load()
    #expect(await model.canQuit { _ in fatalError("nothing to ask about") })
    model.leave = { false }
    var asked: [QuitQuestion] = []
    #expect(
      await model.canQuit {
        asked.append($0)
        return .cancel
      } == false)
    #expect(await model.canQuit { _ in .discard })
    #expect(asked == [.saveFailed])
    try FileManager.default.removeItem(at: directory)
  }
}

actor Counter {
  private(set) var count = 0
  func add() { count += 1 }
}
