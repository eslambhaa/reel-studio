import Foundation

/// What the home screen shows: what is coming, and what is waiting for the user.
public struct HomeSummary: Sendable {
  /// A reel on the platforms where it has the same time and status.
  public struct Item: Identifiable, Equatable, Sendable {
    public let reel: Reel
    public fileprivate(set) var posts: [Post]
    public var id: UUID { posts[0].id }
    public var status: PostStatus { posts[0].status }
    public var scheduledAt: Date? { posts[0].scheduledAt }
    public var platforms: [Platform] { Platform.allCases.filter(posts.map(\.platform).contains) }

    fileprivate func isTogether(with other: Item) -> Bool {
      (reel.id, status, scheduledAt) == (other.reel.id, other.status, other.scheduledAt)
    }
  }

  public let upcoming: [Item]
  public let needsYou: [Item]

  public init(reels: [Reel], posts: [Post], now: Date) {
    let byID = Dictionary(uniqueKeysWithValues: reels.map { ($0.id, $0) })
    let items = posts.compactMap { post in byID[post.reelID].map { Item(reel: $0, posts: [post]) } }
      .sorted {
        ($0.scheduledAt ?? .distantFuture, $0.id.uuidString) < (
          $1.scheduledAt ?? .distantFuture, $1.id.uuidString
        )
      }
    var together: [Item] = []
    for item in items {
      if let index = together.firstIndex(where: { $0.isTogether(with: item) }) {
        together[index].posts += item.posts
      } else {
        together.append(item)
      }
    }
    upcoming = together.filter { $0.status == .scheduled && !$0.posts[0].isOverdue(at: now) }
    needsYou = together.filter {
      [.awaitingApproval, .failed, .missed, .unknown].contains($0.status) || $0.posts[0].isOverdue(at: now)
    }
  }

  public struct Day: Identifiable, Equatable, Sendable {
    public let date: Date
    public let reels: [Reel]
    public var id: Date { date }
  }

  /// Seven days from today, each with the reels coming on it.
  public func week(now: Date, calendar: Calendar = .current) -> [Day] {
    let today = calendar.startOfDay(for: now)
    return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.map { date in
      var reels: [Reel] = []
      for item in upcoming where item.scheduledAt.map({ calendar.isDate($0, inSameDayAs: date) }) ?? false {
        if !reels.contains(item.reel) { reels.append(item.reel) }
      }
      return Day(date: date, reels: reels)
    }
  }
}

/// The reels page's filters.
public enum ReelFilter: CaseIterable, Sendable {
  case all, unfinished, problems

  public func includes(_ entry: ReelEntry, now: Date) -> Bool {
    switch self {
    case .all: true
    case .unfinished: [.draft, .awaitingApproval].contains(entry.status)
    case .problems:
      [.failed, .missed, .unknown].contains(entry.status) || entry.posts.contains { $0.isOverdue(at: now) }
    }
  }
}
