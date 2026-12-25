import Foundation

/// What the home screen shows: what is coming, and what is waiting for the user.
public struct HomeSummary: Sendable {
  public struct Item: Identifiable, Equatable, Sendable {
    public let reel: Reel
    public let post: Post
    public var id: UUID { post.id }
  }

  public let upcoming: [Item]
  public let needsYou: [Item]
  public let publishedReels: Int

  public init(reels: [Reel], posts: [Post], now: Date) {
    let byID = Dictionary(uniqueKeysWithValues: reels.map { ($0.id, $0) })
    let items = posts.compactMap { post in byID[post.reelID].map { Item(reel: $0, post: post) } }
      .sorted {
        ($0.post.scheduledAt ?? .distantFuture, $0.id.uuidString) < (
          $1.post.scheduledAt ?? .distantFuture, $1.id.uuidString
        )
      }
    // A scheduled post always has a time. One whose time passed is not "coming", and must not vanish either.
    func isOverdue(_ post: Post) -> Bool { post.status == .scheduled && post.scheduledAt.map { $0 <= now } ?? true }
    upcoming = items.filter { $0.post.status == .scheduled && !isOverdue($0.post) }
    needsYou = items.filter {
      [.awaitingApproval, .failed, .missed, .unknown].contains($0.post.status) || isOverdue($0.post)
    }
    publishedReels = Set(items.filter { $0.post.status == .published }.map(\.reel.id)).count
  }
}
