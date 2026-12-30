import Foundation
import Testing

@testable import ReelStudioCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let due = now.addingTimeInterval(3600)

private func withApproved(
  on platforms: Set<Platform> = [.instagram], sent: Bool = true, _ body: (ReelStore, ReelEntry) async throws -> Void
) async throws {
  try await withTemporaryDirectory { directory in
    let store = try ReelStore(directory: directory)
    var entry = try await store.save(ReelDraft(reel: sampleReel(), platforms: platforms, scheduledAt: due), at: now)
    entry = try await store.approve(entry, at: now)
    if sent { for post in entry.posts { try await store.markSent(post, at: now) } }
    try await body(store, entry)
  }
}

private func answer(_ post: Post, _ state: RemotePost.State, attempt: Int? = nil) -> RemotePost {
  var remote = RemotePost(id: post.id, attempt: attempt ?? post.attempt, state: state)
  if state == .published {
    (remote.externalId, remote.url) = ("777", "https://www.instagram.com/reel/abc/")
    remote.publishedAt = "2027-01-15T09:00:00.000Z"
  }
  if state == .failed { remote.error = "expired" }
  return remote
}

@Suite struct PublishingTests {
  /// The Mac was off for days. The post may be out, and "missed" would invite a second one.
  @Test func aSentPostNeverExpiresHere() async throws {
    try await withApproved { store, _ in
      let late = due.addingTimeInterval(9 * 86400)
      let read = try await store.library(at: late)
      #expect(read.posts.map(\.status) == [.scheduled])
    }
    try await withApproved(sent: false) { store, _ in
      let read = try await store.library(at: due.addingTimeInterval(3 * 3600))
      #expect(read.posts.map(\.status) == [.missed])
    }
  }

  @Test func tiktokWaitsForTheUser() async throws {
    try await withApproved(on: [.tiktok], sent: false) { store, entry in
      let late = due.addingTimeInterval(9 * 86400)
      let read = try await store.library(at: late)
      #expect(read.posts.map(\.status) == [.scheduled])
      try await store.postedByHand(entry.posts[0].id, at: late)
      #expect(try await store.posts().map(\.status) == [.published])
    }
    try await withApproved { store, entry in
      await #expect(throws: StoreError.changed) { try await store.postedByHand(entry.posts[0].id, at: now) }
    }
  }

  static let results: [(RemotePost.State, PostStatus)] = [
    (.waiting, .scheduled), (.preparing, .scheduled), (.ready, .scheduled), (.publishing, .publishing),
    (.published, .published), (.failed, .failed), (.unknown, .unknown), (.missed, .missed),
  ]

  @Test(arguments: results) func whatTheServiceDidIsTaken(state: RemotePost.State, status: PostStatus) async throws {
    try await withApproved { store, entry in
      let post = entry.posts[0]
      let heard = due.addingTimeInterval(5 * 86400)
      #expect(try await store.absorb([answer(post, state)], at: heard))
      let after = try #require(try await store.posts().first)
      #expect(after.status == status && after.delivery.deliveredAt == heard)
      #expect(after.delivery.externalID == (state == .published ? "777" : nil))
      #expect(after.delivery.failure == (state == .failed ? "expired" : nil))
      #expect(try await !store.absorb([answer(post, state)], at: heard))
    }
  }

  @Test func aLostAnswerIsSettledLater() async throws {
    for (state, status): (RemotePost.State, PostStatus) in [(.published, .published), (.failed, .failed)] {
      try await withApproved { store, entry in
        for step in [.publishing, .unknown, state] {
          let isNew = try await store.absorb([answer(entry.posts[0], step)], at: due)
          #expect(isNew)
        }
        let after = try await store.posts()
        #expect(after.map(\.status) == [status])
      }
    }
  }

  @Test func anAnswerAboutAnOlderApprovalIsIgnored() async throws {
    try await withApproved { store, entry in
      let old = answer(entry.posts[0], .published, attempt: entry.posts[0].attempt - 1)
      let isNew = try await store.absorb([old], at: due)
      let after = try await store.posts()
      #expect(!isNew && after.map(\.status) == [.scheduled])
    }
    try await withApproved(sent: false) { store, entry in
      let isNew = try await store.absorb([answer(entry.posts[0], .published)], at: due)
      #expect(!isNew)
    }
  }

  @Test func nothingChangesASentReelUntilItIsRecalled() async throws {
    try await withApproved { store, entry in
      var draft = entry.draft
      draft.reel.caption = "جديد"
      await #expect(throws: StoreError.handedOver) { try await store.save(draft, at: now) }
      await #expect(throws: StoreError.handedOver) { try await store.cancelApproval(entry.id, at: now) }
      await #expect(throws: StoreError.handedOver) { try await store.delete(entry.id) }
      try await store.markRecalled(entry.posts.map(\.id))
      let open = try await store.cancelApproval(entry.id, at: now)
      #expect(open.posts.map(\.status) == [.awaitingApproval])
      _ = try await store.save(draft, at: now)
      try await store.delete(entry.id)
    }
  }

  @Test func aNewApprovalHasAHigherNumber() async throws {
    try await withApproved { store, entry in
      try await store.markRecalled(entry.posts.map(\.id))
      let open = try await store.cancelApproval(entry.id, at: now)
      let again = try await store.approve(open, at: now.addingTimeInterval(1))
      #expect(again.posts[0].attempt > entry.posts[0].attempt)
      #expect(again.posts[0].delivery == Delivery())
    }
  }

  @Test func approvesForRightNow() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let seen = try await store.save(
        ReelDraft(reel: sampleReel(), platforms: [.instagram, .facebook], scheduledAt: nil), at: now)
      let entry = try await store.approveNow(seen, at: now)
      #expect(entry.posts.allSatisfy { $0.status == .scheduled && $0.scheduledAt == now.addingTimeInterval(5) })
      await #expect(throws: StoreError.changed) { try await store.approveNow(seen, at: now) }
    }
  }

  /// Instagram is out, Facebook failed: only Facebook goes again.
  @Test func onePlatformCanGoAgainAlone() async throws {
    try await withApproved(on: [.instagram, .facebook]) { store, entry in
      let facebook = try #require(entry.posts.first { $0.platform == .facebook })
      let instagram = try #require(entry.posts.first { $0.platform == .instagram })
      try await store.absorb([answer(instagram, .published), answer(facebook, .failed)], at: due)
      await #expect(throws: StoreError.changed) { try await store.retry(instagram.id, at: due) }
      try await store.retry(facebook.id, at: due)
      let after = try await store.posts()
      let again = try #require(after.first { $0.id == facebook.id })
      #expect(again.status == .scheduled && again.delivery == Delivery() && again.attempt > facebook.attempt)
      #expect(after.first { $0.id == instagram.id }?.status == .published)
    }
  }

  @Test func filesOnTheirWaySurviveClosing() async throws {
    try await withTemporaryDirectory { directory in
      let reel = sampleReel()
      let store = try ReelStore(directory: directory)
      try await store.save(reel)
      var upload = Upload(of: reel, until: due.addingTimeInterval(86400 * 3))
      (upload.size, upload.done) = (5 * 1024 * 1024, 2)
      try await store.save(upload, of: reel.id)
      #expect(try await ReelStore(directory: directory).upload(of: reel.id) == upload)
      #expect(upload.pieces == 3 && upload.video.count == 32 && upload.cover == nil)
      #expect(upload.fits(reel, due: due) && !upload.fits(reel, due: due.addingTimeInterval(86400 * 3)))
      var other = reel
      other.coverPath = "media/x/cover.jpg"
      #expect(!upload.fits(other, due: due))
      try await store.delete(reel.id)
      #expect(try await store.upload(of: reel.id) == nil)
    }
  }

  @Test func theOrderSaysEverythingTheServiceNeeds() async throws {
    try await withApproved { _, entry in
      let order = try #require(entry.posts[0].order(for: entry.reel, Upload(of: entry.reel, until: due)))
      let json = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(order)) as? [String: Any])
      #expect(Set(json.keys) == ["reel", "platform", "attempt", "due", "caption", "video", "cover", "images", "account"])
      #expect(json["cover"] is NSNull && json["platform"] as? String == "instagram")
      #expect(json["due"] as? String == "2027-01-15T09:00:00.000Z" && json["attempt"] as? Int == 1_800_000_000_000)
    }
  }

  @Test func onlyInstagramGetsWhatIsInstagrams() async throws {
    try await withApproved(sent: false) { store, entry in
      var reel = entry.reel
      reel.firstComment = "إيه رأيكم؟"
      func order(_ platform: Platform) throws -> PostOrder {
        try #require(Post(reelID: reel.id, platform: platform, status: .scheduled, scheduledAt: due, approvedAt: now).order(for: reel, Upload(of: reel, until: due)))
      }
      let (instagram, facebook) = (try order(.instagram), try order(.facebook))
      #expect(instagram.firstComment == "إيه رأيكم؟")
      #expect(facebook.firstComment == nil)
      #expect(reel.neededService(on: [.instagram, .facebook]) == 8 && reel.neededService(on: [.facebook]) == 0)
      #expect(entry.reel.neededService(on: [.instagram]) == 0)
      var like = entry.reel
      like.answers = .similar
      like.replyLink = nil
      #expect(like.neededService(on: [.instagram]) == 0, "it answers nothing, so nothing holds it")
      like.replyLink = URL(string: "https://example.com/a")
      #expect(like.neededService(on: [.instagram]) == 20)
    }
  }

  /// The reel is out, and only what comes after it failed.
  @Test func whatFailsAfterTheReelIsHeardLater() async throws {
    try await withApproved { store, entry in
      func hear(_ error: String?) async throws -> Post {
        try await store.absorb([.at(entry.posts[0], .published, id: "777", url: "https://www.instagram.com/reel/x/", error: error)], at: due)
        return try #require(try await store.posts().first)
      }
      let out = try await hear(nil)
      #expect(out.status == .published && out.delivery.failure == nil)
      let post = try await hear("comment")
      #expect(post.status == .published && post.delivery.failure == "comment" && post.delivery.url != nil)
    }
  }

  @Test func theNumberGoesUpEvenWhenTheClockGoesBack() async throws {
    try await withApproved(sent: false) { store, entry in
      let open = try await store.cancelApproval(entry.id, at: now)
      let again = try await store.approve(open, at: now.addingTimeInterval(-600))
      #expect(again.posts[0].attempt > entry.posts[0].attempt)
      let read = try await store.posts()
      #expect(read[0].attempt == again.posts[0].attempt)
      await #expect(throws: StoreError.changed) { try await store.markSent(entry.posts[0], at: now) }
    }
  }

  /// The cancel arrived and its answer did not, so here it is still approved.
  @Test func aCancelledOneThatIsStillWantedGetsANewNumber() async throws {
    try await withApproved { store, entry in
      let isNew = try await store.absorb([answer(entry.posts[0], .cancelled)], at: now)
      let after = try await store.posts()
      #expect(isNew && after[0].status == .scheduled && !after[0].isHandedOver)
      #expect(after[0].attempt > entry.posts[0].attempt)
    }
  }

  @Test func onePlatformCanLeaveAReelThatIsOutElsewhere() async throws {
    try await withApproved(on: [.instagram, .facebook]) { store, entry in
      let facebook = try #require(entry.posts.first { $0.platform == .facebook })
      let instagram = try #require(entry.posts.first { $0.platform == .instagram })
      try await store.absorb([answer(instagram, .published)], at: due)
      await #expect(throws: StoreError.handedOver) { try await store.dropPost(facebook.id) }
      await #expect(throws: StoreError.notEditable) { try await store.dropPost(instagram.id) }
      try await store.markRecalled([facebook.id])
      try await store.dropPost(facebook.id)
      #expect(try await store.posts().map(\.platform) == [.instagram])
    }
  }

  @Test func anOldFileWithAnApprovedReelGetsANumber() async throws {
    try await withTemporaryDirectory { directory in
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let old = try Database(file: databaseFile(directory))
      for sql in Schema.migrations.prefix(3) { try old.execute(sql) }
      try old.execute("PRAGMA user_version = 3")
      let id = UUID()
      try old.execute(
        "INSERT INTO reels (id, title, video_path, caption, followers_only, created_at) VALUES ('\(id)', 'ق', 'v', '', 1, '2026-12-25T00:00:00.000Z')")
      try old.execute(
        "INSERT INTO posts (id, reel_id, platform, status, scheduled_at) VALUES ('\(UUID())', '\(id)', 'instagram', 'scheduled', '2027-01-15T09:00:00.000Z')")
      let posts = try await ReelStore(directory: directory).posts()
      #expect(posts.map(\.attempt) == [1])
    }
  }
}
