import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct AppModelTests {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")

  func addApproved(_ reel: Reel, to store: ReelStore, due: Date) async throws {
    let post = Post(reelID: reel.id, platform: .instagram, scheduledAt: due)
    try await store.add(post)
    for event in [PostEvent.submit, .approve] { try await store.apply(event, to: post.id, at: .now) }
  }

  @Test func startsOnHomeWithNothing() async throws {
    let model = AppModel { try ReelStore(directory: directory) }
    await model.load()
    #expect(model.screen == .home)
    #expect(model.reels.isEmpty && model.problem == nil && model.isLoaded && model.knowsReels)
    try FileManager.default.removeItem(at: directory)
  }

  @Test(arguments: [
    (DatabaseError.damaged, AppProblem.damagedData), (.newerVersion(9), .newerData), (.failed("x"), .cannotOpen),
  ]) func explainsWhyDataCannotOpen(error: DatabaseError, problem: AppProblem) async {
    let model = AppModel { throw error }
    await model.load()
    #expect(model.problem == problem)
    #expect(!model.knowsReels)  // "0 reels" would look like lost work
  }

  @Test func loadingMarksLatePosts() async throws {
    let store = try ReelStore(directory: directory)
    let reel = Reel(title: "ريل", videoPath: "/v.mp4")
    try await store.save(reel)
    try await addApproved(reel, to: store, due: .now.addingTimeInterval(-3 * 3600))
    let model = AppModel { store }
    await model.load()
    #expect(model.reels == [reel])
    #expect(model.posts.map(\.status) == [.missed])
    try FileManager.default.removeItem(at: directory)
  }

  @Test func aPostThatGetsLateWhileTheAppIsOpenMovesToNeedsYou() async throws {
    let store = try ReelStore(directory: directory)
    let reel = Reel(title: "ريل", videoPath: "/v.mp4")
    try await store.save(reel)
    try await addApproved(reel, to: store, due: .now.addingTimeInterval(60))
    let model = AppModel { store }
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
    #expect(Screen.allCases == [.home, .reels, .settings])
  }
}
