import Foundation
import Testing

@testable import ReelStudioCore

@Suite struct RemoveTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  /// Out on the page, with a word that is answered there.
  private func withPublished(_ platforms: Set<Platform> = [.facebook], _ body: (ReelStore, ReelEntry) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try ReelStore(directory: directory)
    let reel = Reel(title: "تجربة", videoPath: "v.mp4", replyKeyword: "دليل", replyLink: URL(string: "https://example.com/a"))
    let seen = try await store.save(ReelDraft(reel: reel, platforms: platforms, scheduledAt: now.addingTimeInterval(60)), at: now)
    for post in try await store.approve(seen, at: now).posts where post.platform == .facebook { try await store.markSent(post, at: now) }
    for post in try await store.posts() where post.platform == .facebook { try await store.absorb([remote(post, url: nil)], at: now.addingTimeInterval(120)) }
    try await body(store, try await store.saved(reel.id))
  }
  private func remote(_ post: Post, url: String?) -> RemotePost {
    .at(post, .published, id: "888", url: url)
  }

  @Test func whatWasDeletedStaysDeleted() async throws {
    try await withPublished { store, entry in
      let post = entry.posts[0]
      let before = try await store.replyRules()
      #expect(post.status == .published && before[0].pageIDs == ["888"])
      try await store.markRemoved(post.id)
      // The service still says it is out, and now with its address.
      try await store.absorb([remote(post, url: "https://www.facebook.com/reel/888")], at: now)
      let after = try await store.saved(entry.id).posts[0]
      #expect(after.isRemoved && after.delivery.url == nil && after.delivery.externalID == nil)
      let rules = try await store.replyRules()
      #expect(rules[0].pageIDs.isEmpty)
    }
  }

  @Test func aReelThatIsOutCanLeaveTheListUnlessSomethingIsOnItsWay() async throws {
    try await withPublished { store, entry in
      await #expect(throws: StoreError.notEditable) { try await store.delete(entry.id) }
      try await store.forget(entry.id)
      #expect(try await store.reels().isEmpty)
    }
    try await withPublished([.facebook, .tiktok]) { store, entry in
      #expect(entry.posts.contains { $0.status == .scheduled })
      await #expect(throws: StoreError.handedOver) { try await store.forget(entry.id) }
    }
  }
}
