import Foundation

/// One reel and what it did, on all the platforms it went out on.
public struct ReelResult: Equatable, Sendable {
  public struct Place: Equatable, Sendable {
    public let platform: Platform
    /// nil: the platform did not say.
    public let views: Int?
  }
  /// The app's own reel. nil: it went out without the app.
  public let entry: UUID?
  public let title: String
  public let out: Date
  public let mediaIDs: [String]
  public let places: [Place]
  public let views, comments: Int?

  /// Newest first. The app knows its own reel on every platform; the others are one when they begin with the same line and
  /// went out within three days.
  public static func all(_ numbers: AccountNumbers, entries: [ReelEntry]) -> [ReelResult] {
    let owners = Dictionary(
      entries.flatMap { entry in entry.posts.compactMap { post in post.delivery.externalID.map { ($0, entry) } } }, uniquingKeysWith: { $1 })
    let lines = Dictionary(grouping: numbers.numbers, by: \.media)
    let posts = numbers.media.compactMap { media in (try? StoredDate.date(media.at)).map { (media: media, out: $0) } }
      .sorted { ($0.out, $1.media.id) > ($1.out, $0.media.id) }
    var groups: [[(media: AccountNumbers.Media, out: Date)]] = []
    var known: [String: Int] = [:]
    for post in posts {
      let line = post.media.firstLine
      let keys = [owners[post.media.id].map { "entry \($0.id)" }, line.map { "line \($0)" }].compactMap(\.self)
      let group = keys.lazy.compactMap { known[$0] }.first { n in
        groups[n][0].out.timeIntervalSince(post.out) <= 3 * 86400 && !groups[n].contains { $0.media.platform == post.media.platform }
      }
      if let group { groups[group].append(post) } else { groups.append([post]) }
      for key in keys { known[key] = group ?? groups.count - 1 }
    }
    return groups.map { group in
      let entry = group.lazy.compactMap { owners[$0.media.id] }.first
      let sorted = group.sorted { Platform.allCases.firstIndex(of: $0.media.platform)! < Platform.allCases.firstIndex(of: $1.media.platform)! }
      let places = sorted.map { Place(platform: $0.media.platform, views: lines[$0.media.id]?.compactMap(\.views).max()) }
      let comments = sorted.compactMap { lines[$0.media.id]?.last { $0.comments != nil }?.comments }
      let views = places.compactMap(\.views)
      return ReelResult(
        entry: entry?.id, title: entry?.reel.title ?? sorted.lazy.compactMap(\.media.firstLine).first ?? "", out: group.map(\.out).min()!,
        mediaIDs: sorted.map(\.media.id), places: places, views: views.isEmpty ? nil : views.reduce(0, +),
        comments: comments.isEmpty ? nil : comments.reduce(0, +))
    }
  }

  /// The one that gained the most views in the period.
  public static func best(of all: [ReelResult], in stats: Stats) -> ReelResult? {
    let gained = Dictionary(uniqueKeysWithValues: stats.best.map { ($0.id, $0.gained ?? 0) })
    let most = all.map { (result: $0, gained: $0.mediaIDs.compactMap { gained[$0] }.reduce(0, +)) }.max { $0.gained < $1.gained }
    return most.flatMap { $0.gained > 0 ? $0.result : nil }
  }

  /// 2: twice the usual, on the platform where it was seen the most. nil: too early, or too few to compare with.
  public func times(_ numbers: AccountNumbers, now: Date) -> Double? {
    let scored = Scored.all(numbers, now: now)
    guard let mine = scored.filter({ mediaIDs.contains($0.media.id) }).max(by: { $0.views < $1.views }),
      scored.count(where: { $0.media.platform == mine.media.platform }) > 5
    else { return nil }
    return mine.times
  }
}

extension AccountNumbers.Media {
  public var firstLine: String? {
    caption.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
  }
}

/// Since midnight, by the user's own clock.
public struct Today: Equatable, Sendable {
  /// Under all the posts. nil: not measured yet today.
  public let comments: Int?
  public let replies, files: Int

  public init(_ log: [ReplyLogEntry], _ numbers: AccountNumbers, now: Date, calendar: Calendar = .current) {
    let results = log.filter { calendar.isDate($0.at, inSameDayAs: now) }.map(\.result)
    replies = results.count { [.sent, .answered].contains($0) }
    files = results.count { $0 == .fileSent }
    // The statistics end with yesterday, so for them it is tomorrow. Their days are in UTC: near midnight that is another day.
    let isSameDay = calendar.component(.day, from: now) == NumberDay.calendar.component(.day, from: now)
    let tomorrow = Stats(numbers, files: [], period: .week, now: NumberDay.adding(1, to: now))
    comments = isSameDay && numbers.numbers.contains { $0.day == NumberDay.name(now) } ? tomorrow.comments.points.last?.value : nil
  }
}
