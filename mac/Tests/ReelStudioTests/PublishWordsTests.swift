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

  /// Its time came and the service has it. "Scheduled" then looks like it is stuck.
  @Test func afterItsTimeItIsBeingMadeReady() async throws {
    try await withApproved([.instagram]) { store, entry in
      #expect(!entry.posts[0].isBeingMadeReady(at: now.addingTimeInterval(90)), "the service does not have it yet")
      try await store.markSent(entry.posts[0], at: now)
      try await store.absorb([.taken(entry.posts[0])], at: now)
      let post = try await store.posts()[0]
      #expect(!post.isBeingMadeReady(at: now) && post.isBeingMadeReady(at: now.addingTimeInterval(90)))
      #expect(post.badge(at: now).text == PostStatus.scheduled.badge.text)
      #expect(post.badge(at: now.addingTimeInterval(90)).text != PostStatus.scheduled.badge.text)
      #expect(!post.isBeingMadeReady(at: now.addingTimeInterval(3600)), "minutes were promised, and home already asks about it")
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
      let editor = ReelEditor(entry, in: library) { entry, _ in
        guard allowed else { throw ServiceError.offline }
        try await store.markRecalled(entry.posts.map(\.id))
      }
      await editor.unlock(at: now)
      #expect(editor.isLocked == !allowed && (editor.failure == nil) == allowed)
      if !allowed { #expect(await editor.delete() == false) }
    }
  }

  /// Meta hides what an unpublished app posts from everyone but its owner, and only a stranger can tell.
  @Test func onlyTheFirstReelOnFacebookIsAskedAbout() async throws {
    #expect([Guide.facebook, .shared].allSatisfy { $0.screens.last?.page == .publish }, "before the page is connected")
    try await withApproved([.instagram, .facebook]) { store, _ in
      func library() async throws -> [ReelEntry] {
        let all = try await store.library(at: now)
        return ReelEntry.group(all.reels, all.posts)
      }
      func publish(_ entry: ReelEntry) async throws -> [ReelEntry] {
        for post in entry.posts {
          try await store.markSent(post, at: now)
          try await store.absorb([RemotePost(id: post.id, attempt: post.attempt, state: .published)], at: now)
        }
        return try await library()
      }
      var entries = try await library()
      #expect(entries[0].posts.allSatisfy { !entries.asksWhoSees($0) }, "it is not out yet")
      entries = try await publish(entries[0])
      #expect(entries[0].posts.filter(entries.asksWhoSees).map(\.platform) == [.facebook])
      let next = ReelDraft(reel: Reel(title: "ت", videoPath: "v"), platforms: [.facebook], scheduledAt: now.addingTimeInterval(60))
      entries = try await publish(try await store.approve(try await store.save(next, at: now), at: now))
      #expect(entries.flatMap(\.posts).allSatisfy { !entries.asksWhoSees($0) })
    }
  }
}
