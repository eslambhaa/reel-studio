import Foundation
import Testing

@testable import ReelStudioCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func post(_ status: PostStatus, due: Date? = now, reel: UUID = UUID(), on platform: Platform = .instagram)
  -> Post
{
  Post(reelID: reel, platform: platform, status: status, scheduledAt: due, approvedAt: status == .scheduled ? now : nil)
}

private struct Rule: Decodable { let from: PostStatus, event: PostEvent, to: PostStatus }
/// Allowed by the table, refused because of the time. null: the post has no time.
private struct Refusal: Decodable { let from: PostStatus, event: PostEvent, minutesLate: Double? }

@Suite struct PostTests {
  /// Every status with every event: only the shared table's moves are allowed.
  @Test func followsTheSharedTableAndNothingElse() throws {
    let data = try Data(contentsOf: repoRoot.appending(path: "shared/cases/post-status.json"))
    let rules = try JSONDecoder().decode([Rule].self, from: data)
    #expect(rules.count == 13)
    for status in PostStatus.allCases {
      for event in PostEvent.allCases {
        let before = post(status)
        var after = before
        if let rule = rules.first(where: { $0.from == status && $0.event == event }) {
          try after.apply(event, at: now)
          #expect(after.status == rule.to, "\(status) + \(event)")
        } else {
          #expect(throws: TransitionError(from: status, event: event)) { try after.apply(event, at: now) }
          #expect(after == before)
        }
      }
    }
  }

  /// One reel, several platforms: what needs attention first is what the reel shows.
  @Test func theWorstStatusLeads() {
    #expect(PostStatus.leading([.published, .scheduled, .missed]) == .missed)
    #expect(PostStatus.leading([.scheduled, .awaitingApproval]) == .awaitingApproval)
    #expect(PostStatus.leading([.published, .draft]) == .draft)
    #expect(PostStatus.leading([.publishing, .awaitingApproval]) == .awaitingApproval)
    #expect(PostStatus.leading([]) == .draft)
    #expect(PostStatus.allCases.allSatisfy { PostStatus.leading([$0]) == $0 })
  }

  @Test func refusesTheSharedCases() throws {
    let data = try Data(contentsOf: repoRoot.appending(path: "shared/cases/post-refusals.json"))
    let refusals = try JSONDecoder().decode([Refusal].self, from: data)
    #expect(refusals.count == 2)
    for refusal in refusals {
      let before = post(refusal.from, due: refusal.minutesLate.map { now.addingTimeInterval(-$0 * 60) })
      var after = before
      #expect(throws: TransitionError(from: refusal.from, event: refusal.event)) {
        try after.apply(refusal.event, at: now)
      }
      #expect(after == before)
    }
  }

  @Test func approvalIsRecordedAndEditingRemovesIt() throws {
    var item = post(.awaitingApproval)
    try item.apply(.approve, at: now)
    #expect(item.approvedAt == now)
    try item.apply(.edit, at: now)
    #expect(item.approvedAt == nil)
    #expect(item.status == .awaitingApproval)
  }

  @Test func lateBoundary() {
    let item = post(.scheduled)
    #expect(!item.isTooLate(at: now.addingTimeInterval(120 * 60)))
    #expect(item.isTooLate(at: now.addingTimeInterval(120 * 60 + 1)))
    #expect(!post(.published).isTooLate(at: now.addingTimeInterval(1_000_000)))
  }

  @Test func latePostsAreMarkedAndSaved() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel()
      try await store.save(reel)
      let late = try await store.addApproved(reel, on: .instagram, due: now)
      let soon = try await store.addApproved(reel, on: .facebook, due: now.addingTimeInterval(200 * 60))
      let read = try await store.library(at: now.addingTimeInterval(121 * 60)).posts
      #expect(read.first { $0.id == late.id }?.status == .missed)
      let saved = try await ReelStore(directory: directory).posts()
      #expect(saved.first { $0.id == late.id }?.status == .missed)
      #expect(saved.first { $0.id == soon.id } == soon)
    }
  }

  @Test func changingAnApprovedReelCancelsItsApproval() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      var reel = sampleReel()
      try await store.save(reel)
      let approved = try await store.addApproved(reel, due: now)
      try await store.save(reel)  // nothing changed
      #expect(try await store.posts().map(\.status) == [.scheduled])
      reel.caption = "كلام جديد"
      try await store.save(reel)
      let saved = try #require(try await store.posts().first)
      #expect(saved.status == .awaitingApproval && saved.approvedAt == nil)
      // The copy read before the change still says "approved". It must not get back in, or start.
      await #expect(throws: DatabaseError.self) { try await store.add(approved) }
      await #expect(throws: TransitionError(from: .awaitingApproval, event: .start)) {
        try await store.apply(.start, to: approved.id, at: now)
      }
      #expect(try await store.posts() == [saved])
    }
  }

  @Test func aNewPostIsADraftAndIsAddedOnce() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel()
      try await store.save(reel)
      await #expect(throws: DatabaseError.self) { try await store.add(post(.scheduled, reel: reel.id)) }
      let draft = post(.draft, reel: reel.id)
      try await store.add(draft)
      try await store.apply(.submit, to: draft.id, at: now)
      await #expect(throws: DatabaseError.self) { try await store.add(draft) }
      #expect(try await store.posts().map(\.status) == [.awaitingApproval])
      await #expect(throws: DatabaseError.self) { try await store.apply(.submit, to: UUID(), at: now) }
    }
  }

  @Test func aNewTimeNeedsANewApproval() throws {
    var item = post(.scheduled)
    try item.reschedule(to: now.addingTimeInterval(60), at: now)
    #expect(item.status == .awaitingApproval && item.approvedAt == nil)
    #expect(item.scheduledAt == now.addingTimeInterval(60))
    var draft = post(.draft, due: nil)
    try draft.reschedule(to: now, at: now)
    #expect(draft.status == .draft && draft.scheduledAt == now)
    var live = post(.published)
    #expect(throws: TransitionError(from: .published, event: .edit)) { try live.reschedule(to: now, at: now) }
  }

  @Test func aPostNeedsItsReel() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      await #expect(throws: DatabaseError.self) { try await store.add(post(.draft)) }
    }
  }
}
