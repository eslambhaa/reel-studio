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
  /// 2: twice the usual. nil: too early, or too few to compare with.
  public internal(set) var times: Double?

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
      let (owner, line) = (owners[post.media.id]?.id, post.media.firstLine)
      let keys = [owner.map { "entry \($0)" }, line.map { "line \($0)" }].compactMap(\.self)
      let group = keys.lazy.compactMap { known[$0] }.first { n in
        let others = Set(groups[n].compactMap { owners[$0.media.id]?.id })
        let isKnown = owner.map(others.contains) ?? false  // then it does not matter when, as after trying again
        return isKnown || (owner == nil || others.isEmpty) && groups[n][0].out.timeIntervalSince(post.out) <= 3 * 86400
          && !groups[n].contains { $0.media.platform == post.media.platform }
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

  /// On the platform where it was seen the most.
  func times(among scored: [Scored]) -> Double? {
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
  public let replies, files: Int

  init(replies: Int, files: Int) { (self.replies, self.files) = (replies, files) }

  public init(_ log: [ReplyLogEntry], now: Date, calendar: Calendar = .current) {
    let results = log.filter { calendar.isDate($0.at, inSameDayAs: now) }.map(\.result)
    self.init(replies: results.count { [.sent, .answered].contains($0) }, files: results.count { $0 == .fileSent })
  }
}

/// What the home page takes from the numbers. Worked out when they change: it goes over all of them many times.
public struct HomeNumbers: Sendable {
  public let week, month: Stats
  public let last, best: ReelResult?
  /// Who got the file, by the reel's rule.
  public let files: [UUID: Int]
  /// Under all the posts. nil: not known for today alone.
  public let commentsToday: Int?

  public init(_ numbers: AccountNumbers, files: [Date], entries: [ReelEntry], log: [ReplyLogEntry], now: Date) {
    (week, month) = (Stats(numbers, files: files, period: .week, now: now), Stats(numbers, files: files, period: .month, now: now))
    let (all, scored) = (ReelResult.all(numbers, entries: entries), Scored.all(numbers, now: now))
    func compared(_ result: ReelResult?) -> ReelResult? {
      guard var result else { return nil }
      result.times = result.times(among: scored)
      return result
    }
    (last, best) = (compared(all.first), compared(ReelResult.best(of: all, in: week)))
    // The journey ends with yesterday, and a new reel's files are of today.
    self.files = Journey(log, period: .quarter, now: NumberDay.adding(1, to: now)).files
    // The numbers' days are in UTC: around midnight that is another day than the user's.
    var here = Calendar(identifier: .gregorian)
    here.timeZone = .current
    let isSameDay = here.component(.day, from: now) == NumberDay.calendar.component(.day, from: now)
    commentsToday = isSameDay ? Self.comments(on: now, numbers) : nil
  }

  /// Only when every platform was measured yesterday too: what came in the days between would look like today's.
  static func comments(on now: Date, _ numbers: AccountNumbers) -> Int? {
    let (today, yesterday) = (NumberDay.name(now), NumberDay.name(NumberDay.adding(-1, to: now)))
    let week = NumberDay.name(NumberDay.adding(-7, to: now))
    let media = Dictionary(numbers.media.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    let lines = Dictionary(grouping: numbers.numbers.filter { $0.day >= week && $0.comments != nil }, by: { media[$0.media]?.platform })
    guard !lines.isEmpty, lines.values.allSatisfy({ lines in [today, yesterday].allSatisfy { day in lines.contains { $0.day == day } } }) else { return nil }
    let before = Dictionary(lines.values.joined().filter { $0.day == yesterday }.map { ($0.media, $0.comments ?? 0) }, uniquingKeysWith: { $1 })
    return lines.values.joined().filter { $0.day == today }.map { line in
      let isNew = media[line.media]?.at.hasPrefix(today) ?? false
      return max(0, (line.comments ?? 0) - (before[line.media] ?? (isNew ? 0 : line.comments ?? 0)))
    }.reduce(0, +)
  }
}
