import Foundation
import ReelStudioCore
import Testing

@testable import ReelStudio

@MainActor @Suite struct PublishWordsTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func withApproved(_ platforms: Set<Platform>, _ body: (ReelStore, ReelEntry) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ReelStore(directory: directory)
    let draft = ReelDraft(
      reel: Reel(title: "ر", videoPath: "v"), platforms: platforms, scheduledAt: now.addingTimeInterval(60))
    try await body(store, try await store.approve(try await store.save(draft, at: now), at: now))
  }

  /// The word "scheduled" is a promise. It is made only when the service has every part of the reel.
  @Test func scheduledIsSaidOnlyWhenTheServiceHasIt() async throws {
    try await withApproved([.instagram, .facebook]) { store, entry in
      let promise = PostStatus.scheduled.badge.text
      #expect(entry.posts.badge.text != promise)
      try await store.markSent(entry.posts[0], at: now)
      try await store.absorb([.taken(entry.posts[0])], at: now)
      var posts = try await store.posts()
      #expect(posts.badge.text != promise)
      try await store.markSent(entry.posts[1], at: now)
      try await store.absorb([.taken(entry.posts[1])], at: now)
      posts = try await store.posts()
      #expect(posts.badge.text == promise)
    }
  }

  @Test func tiktokNeverPromisesToGoOutByItself() async throws {
    try await withApproved([.tiktok]) { _, entry in
      #expect(entry.posts.badge.text != PostStatus.scheduled.badge.text)
    }
  }

  @Test func everyFailureSaysWhatToDo() async throws {
    for code in ["expired", "not connected", "video", "not published", "other account", "9007"] {
      try await withApproved([.instagram]) { store, entry in
        try await store.markSent(entry.posts[0], at: now)
        var remote = RemotePost(id: entry.posts[0].id, attempt: entry.posts[0].attempt, state: .failed)
        remote.error = code
        try await store.absorb([remote], at: now)
        let posts = try await store.posts()
        #expect(posts[0].failureText?.contains("حاول") == true || posts[0].failureText?.contains("جرّب") == true, "\(code)")
      }
    }
    #expect(Set(Publisher.Problem.allCases.map(\.text)).count == Publisher.Problem.allCases.count)
  }

  @Test func anEditorTakesTheReelBackBeforeItOpensOrDeletesIt() async throws {
    struct No: Error {}
    for allowed in [true, false] {
      let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
      defer { try? FileManager.default.removeItem(at: directory) }
      let library = try Library(directory: directory)
      let draft = ReelDraft(
        reel: Reel(title: "ر", videoPath: "media/x/v.mp4"), platforms: [.instagram], scheduledAt: now.addingTimeInterval(60))
      let store = library.store
      let entry = try await store.approve(try await store.save(draft, at: now), at: now)
      try await store.markSent(entry.posts[0], at: now)
      let editor = ReelEditor(entry, in: library) { entry in
        guard allowed else { throw ServiceError.offline }
        try await store.markRecalled(entry.posts.map(\.id))
      }
      await editor.unlock(at: now)
      #expect(editor.isLocked == !allowed && (editor.failure == nil) == allowed)
      if !allowed { #expect(await editor.delete() == false) }
    }
  }
}
