import Foundation
import Testing

@testable import ReelStudioCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let due = now.addingTimeInterval(3600)

private func draft(
  _ reel: Reel = sampleReel(), on platforms: Set<Platform> = [.instagram, .facebook], due: Date? = due
)
  -> ReelDraft
{
  ReelDraft(reel: reel, platforms: platforms, scheduledAt: due)
}

private func withStore(_ body: (ReelStore) async throws -> Void) async throws {
  try await withTemporaryDirectory { try await body(ReelStore(directory: $0)) }
}

@Suite struct ApprovalTests {
  @Test func approvesOnlyWhatWasOnScreen() async throws {
    try await withStore { store in
      var draft = draft()
      let seen = try await store.save(draft, at: now)
      draft.reel.caption = "كلام جديد"
      _ = try await store.save(draft, at: now)
      await #expect(throws: StoreError.changed) { try await store.approve(seen, at: now) }
      #expect(try await store.posts().filter { $0.approvedAt != nil }.isEmpty)
    }
  }

  /// The title is seen and corrected at the moment of approval: both, or neither.
  @Test func aNewTitleGoesInWithTheApproval() async throws {
    try await withStore { store in
      let seen = try await store.save(draft(), at: now)
      let approved = try await store.approve(seen, title: "عنوان للناس", at: now)
      #expect(approved.reel.title == "عنوان للناس" && approved.posts.allSatisfy { $0.status == .scheduled })
      #expect(try await store.reels().map(\.title) == ["عنوان للناس"])
      let late = try await store.save(draft(sampleReel(), due: now), at: now)
      await #expect(throws: StoreError.timePassed) { try await store.approve(late, title: "غيره", at: now) }
      #expect(try await !store.reels().contains { $0.title == "غيره" })
    }
  }

  @Test func approvingADeletedReelIsRefused() async throws {
    try await withStore { store in
      let seen = try await store.save(draft(), at: now)
      try await store.delete(seen.id)
      await #expect(throws: StoreError.changed) { try await store.approve(seen, at: now) }
    }
  }

  @Test func approvingSchedulesEveryChosenPlatform() async throws {
    try await withStore { store in
      let seen = try await store.save(draft(), at: now)
      #expect(seen.status == .draft && Set(seen.posts.map(\.platform)) == [.instagram, .facebook])
      let approved = try await store.approve(seen, at: now)
      #expect(approved.posts.map(\.status) == [.scheduled, .scheduled])
      #expect(approved.posts.map(\.approvedAt) == [now, now])
      #expect(approved.posts.map(\.scheduledAt) == [due, due])
    }
  }

  @Test(arguments: [0.0, -60]) func aPassedTimeApprovesNothing(seconds: Double) async throws {
    try await withStore { store in
      let seen = try await store.save(draft(due: now.addingTimeInterval(seconds)), at: now)
      await #expect(throws: StoreError.timePassed) { try await store.approve(seen, at: now) }
      #expect(try await store.posts().map(\.status) == [.draft, .draft])
    }
  }

  @Test func aReelWithoutPlatformsOrTimeIsNotApproved() async throws {
    try await withStore { store in
      let none = try await store.save(draft(on: []), at: now)
      await #expect(throws: StoreError.noPlatform) { try await store.approve(none, at: now) }
      let timeless = try await store.save(draft(due: nil), at: now)
      await #expect(throws: TransitionError.self) { try await store.approve(timeless, at: now) }
      #expect(try await store.posts().map(\.status) == [.draft, .draft])
    }
  }

  @Test func entryIsTheSameAfterReopening() async throws {
    try await withTemporaryDirectory { directory in
      let precise = Date(timeIntervalSince1970: 1_800_000_000.123_456_7)
      let saved = try await ReelStore(directory: directory).save(
        draft(sampleReel(createdAt: precise), due: precise.addingTimeInterval(3600)), at: precise)
      let reopened = try ReelStore(directory: directory)
      let approved = try await reopened.approve(saved, at: precise)
      let again = try await ReelStore(directory: directory).library(at: precise)
      #expect(ReelEntry.group(again.reels, again.posts) == [approved])
    }
  }

  @Test func savingTheSameDraftKeepsTheApproval() async throws {
    try await withStore { store in
      let draft = draft()
      let approved = try await store.approve(store.save(draft, at: now), at: now)
      #expect(try await store.save(draft, at: now) == approved)
      #expect(try await store.save(approved.draft, at: now) == approved)
    }
  }

  @Test func aNewTimeCancelsTheApproval() async throws {
    try await withStore { store in
      var draft = draft()
      _ = try await store.approve(store.save(draft, at: now), at: now)
      draft.scheduledAt = due.addingTimeInterval(60)
      let saved = try await store.save(draft, at: now)
      #expect(saved.posts.map(\.status) == [.awaitingApproval, .awaitingApproval])
      #expect(saved.draft.scheduledAt == draft.scheduledAt)
    }
  }

  @Test func aRemovedPlatformLosesItsPost() async throws {
    try await withStore { store in
      var draft = draft()
      _ = try await store.approve(store.save(draft, at: now), at: now)
      draft.platforms = [.instagram]
      let saved = try await store.save(draft, at: now)
      #expect(saved.posts.map(\.platform) == [.instagram] && saved.status == .awaitingApproval)
    }
  }

  @Test func anAddedPlatformNeedsApproval() async throws {
    try await withStore { store in
      var draft = draft(on: [.instagram])
      _ = try await store.approve(store.save(draft, at: now), at: now)
      draft.platforms = [.instagram, .facebook]
      let saved = try await store.save(draft, at: now)
      #expect(saved.posts.filter { $0.approvedAt != nil || $0.status == .scheduled }.isEmpty)
      #expect(saved.posts.map(\.scheduledAt) == [due, due])
    }
  }

  @Test func noTimeMeansNotChosenYetAndKeepsTheSavedOne() async throws {
    try await withStore { store in
      var draft = draft()
      _ = try await store.save(draft, at: now)
      draft.scheduledAt = nil
      #expect(try await store.save(draft, at: now).draft.scheduledAt == due)
    }
  }

  @Test func cancelApprovalOpensTheReel() async throws {
    try await withStore { store in
      let approved = try await store.approve(store.save(draft(), at: now), at: now)
      let open = try await store.cancelApproval(approved.id, at: now)
      #expect(open.status == .awaitingApproval && open.posts.compactMap(\.approvedAt).isEmpty)
      #expect(open.draft == approved.draft)
    }
  }

  @Test(arguments: [PostStatus.publishing, .published, .unknown])
  func aReelBeingPublishedCannotChange(status: PostStatus) async throws {
    try await withStore { store in
      var draft = draft(on: [.instagram])
      let approved = try await store.approve(store.save(draft, at: now), at: now)
      let events: [PostEvent] =
        switch status {
        case .published: [.start, .succeed]
        case .unknown: [.start, .loseTrack]
        default: [.start]
        }
      for event in events { try await store.apply(event, to: approved.posts[0].id, at: due) }
      draft.reel.title = "غيره"
      await #expect(throws: StoreError.notEditable) { try await store.save(draft, at: due) }
      await #expect(throws: StoreError.notEditable) { try await store.cancelApproval(approved.id, at: due) }
      await #expect(throws: StoreError.notEditable) { try await store.delete(approved.id) }
      #expect(try await store.reels().first?.title == approved.reel.title)
      #expect(try await store.posts().map(\.status) == [status])
    }
  }

  @Test func aMissedReelNeedsANewTimeThenApproval() async throws {
    try await withStore { store in
      var draft = draft(on: [.instagram])
      _ = try await store.approve(store.save(draft, at: now), at: now)
      let later = due.addingTimeInterval(3 * 3600)
      let library = try await store.library(at: later)
      let missed = try #require(ReelEntry.group(library.reels, library.posts).first)
      #expect(missed.status == .missed)
      await #expect(throws: TransitionError.self) { try await store.approve(missed, at: later) }
      draft.scheduledAt = later.addingTimeInterval(600)
      let moved = try await store.save(draft, at: later)
      #expect(moved.status == .awaitingApproval)
      #expect(try await store.approve(moved, at: later).status == .scheduled)
    }
  }
}
