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
  /// TikTok: the user put it up and says so.
  case postByHand
}

public struct TransitionError: Error, Equatable {
  public let from: PostStatus
  public let event: PostEvent
}

/// Where a post is on its way out, and what came of it.
public struct Delivery: Equatable, Sendable {
  /// First sent to the service. The answer may have been lost.
  public internal(set) var sentAt: Date?
  /// The service said it has it.
  public internal(set) var deliveredAt: Date?
  public internal(set) var publishedAt: Date?
  /// The platform's own number for it.
  public internal(set) var externalID: String?
  public internal(set) var url: URL?
  /// The service's word for why it failed.
  public internal(set) var failure: String?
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
  public internal(set) var delivery = Delivery()
  /// Which approval an order to the service is for. A newer one always has a higher number: the clock can go back.
  public internal(set) var attempt = 0
  /// Whose account it was approved for: the platform's own number for it. nil: none was connected yet.
  public internal(set) var account: String?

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
      attempt = nextAttempt(at: now)
    case (.awaitingApproval, .edit), (.scheduled, .edit), (.failed, .edit), (.missed, .edit):
      status = .awaitingApproval
      (approvedAt, account, delivery) = (nil, nil, Delivery())
    case (.scheduled, .start):
      guard !isTooLate(at: now) else { throw refused }
      status = .publishing
    case (.scheduled, .expire): status = .missed
    case (.publishing, .succeed), (.unknown, .confirmPublished), (.scheduled, .postByHand): status = .published
    case (.publishing, .failBeforeSend): status = .failed
    case (.unknown, .confirmNotPublished): (status, delivery.url) = (.failed, nil)
    case (.publishing, .loseTrack): status = .unknown
    default: throw refused
    }
  }

  /// The same approval under a new number, for an order that replaces one the service let go of.
  mutating func renewApproval(at now: Date) {
    guard status == .scheduled else { return }
    (approvedAt, delivery, attempt) = (now.wholeMilliseconds, Delivery(), nextAttempt(at: now))
  }

  private func nextAttempt(at now: Date) -> Int { max(attempt + 1, Int((now.timeIntervalSince1970 * 1000).rounded())) }

  /// A new time is an edit, so an approved post needs approving again.
  public mutating func reschedule(to date: Date, at now: Date) throws(TransitionError) {
    if status != .draft { try apply(.edit, at: now) }
    scheduledAt = date.wholeMilliseconds
  }

  /// The service may publish it at any moment, so nothing here changes it before the service lets go of it.
  public var isHandedOver: Bool { status == .scheduled && delivery.sentAt != nil }

  /// It was out, and was deleted from the platform. Written as the failure: an older app shows it as published.
  static let removed = "removed"
  public var isRemoved: Bool { status == .published && delivery.failure == Self.removed }

  /// Once it starts going out, the reel must stay as it was approved.
  var isLockedForGood: Bool { [.publishing, .published, .unknown].contains(status) }

  /// Its time came and it has not started. Not "coming", and it must not vanish from the screen either.
  /// One the service has gets a few minutes: going out takes them. YouTube takes longer.
  public func isOverdue(at now: Date) -> Bool {
    status == .scheduled && scheduledAt.map { $0.addingTimeInterval(isHandedOver ? (platform == .youtube ? 75 : 15) * 60 : 0) <= now } ?? true
  }

  /// TikTok waits for the user, however long.
  public func isTooLate(at now: Date) -> Bool {
    guard status == .scheduled, platform != .tiktok, let scheduledAt else { return false }
    return now.timeIntervalSince(scheduledAt) > Self.latestStart
  }
}
