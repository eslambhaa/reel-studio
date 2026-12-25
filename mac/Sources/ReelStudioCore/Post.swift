import Foundation

public enum PostStatus: String, Codable, CaseIterable, Sendable {
  case draft, awaitingApproval, scheduled, publishing, published, failed, missed
  /// Sent, but the platform never confirmed. A person must check before anything is sent again.
  case unknown

  /// What a reel shows when its platforms differ: the one that needs attention first.
  public static func leading(_ statuses: [PostStatus]) -> PostStatus {
    let order: [PostStatus] = [
      .unknown, .failed, .missed, .awaitingApproval, .publishing, .scheduled, .draft, .published,
    ]
    return order.first(where: statuses.contains) ?? .draft
  }
}

public enum PostEvent: String, Codable, CaseIterable, Sendable {
  case submit, approve, edit, start, succeed, failBeforeSend, loseTrack, expire, confirmPublished, confirmNotPublished
}

public struct TransitionError: Error, Equatable {
  public let from: PostStatus
  public let event: PostEvent
}

/// One reel on one platform.
public struct Post: Identifiable, Equatable, Sendable {
  public static let latestStart: TimeInterval = 120 * 60

  public let id: UUID
  public let reelID: UUID
  public let platform: Platform
  public private(set) var status: PostStatus
  public private(set) var approvedAt: Date?
  public private(set) var scheduledAt: Date?

  public init(reelID: UUID, platform: Platform, scheduledAt: Date? = nil) {
    self.init(reelID: reelID, platform: platform, status: .draft, scheduledAt: scheduledAt, approvedAt: nil)
  }

  init(id: UUID = UUID(), reelID: UUID, platform: Platform, status: PostStatus, scheduledAt: Date?, approvedAt: Date?) {
    self.id = id
    self.reelID = reelID
    self.platform = platform
    self.status = status
    self.scheduledAt = scheduledAt?.wholeMilliseconds
    self.approvedAt = approvedAt?.wholeMilliseconds
  }

  /// The allowed moves are shared with the Windows app in shared/cases/post-status.json.
  public mutating func apply(_ event: PostEvent, at now: Date) throws(TransitionError) {
    let refused = TransitionError(from: status, event: event)
    switch (status, event) {
    case (.draft, .submit):
      status = .awaitingApproval
    case (.awaitingApproval, .approve):
      guard scheduledAt != nil else { throw refused }
      status = .scheduled
      approvedAt = now.wholeMilliseconds
    case (.awaitingApproval, .edit), (.scheduled, .edit), (.failed, .edit), (.missed, .edit):
      status = .awaitingApproval
      approvedAt = nil
    case (.scheduled, .start):
      guard !isTooLate(at: now) else { throw refused }
      status = .publishing
    case (.scheduled, .expire): status = .missed
    case (.publishing, .succeed), (.unknown, .confirmPublished): status = .published
    case (.publishing, .failBeforeSend), (.unknown, .confirmNotPublished): status = .failed
    case (.publishing, .loseTrack): status = .unknown
    default: throw refused
    }
  }

  /// A new time is an edit, so an approved post needs approving again.
  public mutating func reschedule(to date: Date, at now: Date) throws(TransitionError) {
    if status != .draft { try apply(.edit, at: now) }
    scheduledAt = date.wholeMilliseconds
  }

  /// Once it starts going out, the reel must stay as it was approved.
  var isLockedForGood: Bool { [.publishing, .published, .unknown].contains(status) }

  /// Its time came and it has not started. Not "coming", and it must not vanish from the screen either.
  public func isOverdue(at now: Date) -> Bool { status == .scheduled && scheduledAt.map { $0 <= now } ?? true }

  public func isTooLate(at now: Date) -> Bool {
    guard status == .scheduled, let scheduledAt else { return false }
    return now.timeIntervalSince(scheduledAt) > Self.latestStart
  }
}
