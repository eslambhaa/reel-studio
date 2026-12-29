import Foundation

/// What the user edits: the reel, where it goes, and when. One time for every platform.
public struct ReelDraft: Equatable, Sendable {
  public var reel: Reel
  public var platforms: Set<Platform>
  /// nil: not chosen yet. It never erases a time that is already saved.
  public var scheduledAt: Date?

  public init(reel: Reel, platforms: Set<Platform>, scheduledAt: Date? = nil) {
    (self.reel, self.platforms, self.scheduledAt) = (reel, platforms, scheduledAt)
  }
}

/// A reel with its posts, as stored. Approving takes one of these, so only what was shown can be approved.
public struct ReelEntry: Identifiable, Equatable, Sendable {
  public let reel: Reel
  public let posts: [Post]
  public var id: UUID { reel.id }

  public var status: PostStatus { PostStatus.leading(posts.map(\.status)) }
  /// On one platform at least. From then its reply is changed in the replies page, and not with the reel.
  public var isOut: Bool { posts.contains { $0.status == .published } }

  public var draft: ReelDraft {
    ReelDraft(reel: reel, platforms: Set(posts.map(\.platform)), scheduledAt: posts.compactMap(\.scheduledAt).min())
  }

  public static func group(_ reels: [Reel], _ posts: [Post]) -> [ReelEntry] {
    let posts = Dictionary(grouping: posts, by: \.reelID)
    return reels.map { ReelEntry(reel: $0, posts: posts[$0.id] ?? []) }
  }
}

public enum StoreError: Error, Equatable {
  /// The reel is not what the user was looking at any more.
  case changed
  /// Already on its way out, or out.
  case notEditable
  case timePassed
  case noPlatform
  /// The service has it. It has to let go first.
  case handedOver
}
