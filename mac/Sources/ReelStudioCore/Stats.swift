import Foundation

/// The numbers as the service gives them. A day is "2026-12-27", in UTC.
public struct AccountNumbers: Codable, Equatable, Sendable {
  public struct Day: Codable, Equatable, Sendable {
    public let day: String
    public let followers: Int?
    /// nil: Instagram, as the service sends it.
    public var platform: Platform?
    /// Of everything on the channel since it began, where the platform says so.
    public var views: Int?
    public init(day: String, followers: Int?, platform: Platform? = nil, views: Int? = nil) {
      (self.day, self.followers, self.platform, self.views) = (day, followers, platform, views)
    }
    public var place: Platform { platform ?? .instagram }
  }
  /// What a whole account gained on a day, for the days before posts were counted one by one.
  public struct Past: Codable, Equatable, Sendable {
    public let platform: Platform
    public let day: String
    public let views, followers: Int?
    public init(platform: Platform, day: String, views: Int?, followers: Int?) {
      (self.platform, self.day, self.views, self.followers) = (platform, day, views, followers)
    }
  }
  public struct Media: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let platform: Platform
    public let caption: String
    public let permalink: String
    public let at: String
    public init(id: String, platform: Platform, caption: String = "", permalink: String = "", at: String) {
      (self.id, self.platform, self.caption, self.permalink, self.at) = (id, platform, caption, permalink, at)
    }
  }
  public struct Line: Codable, Equatable, Sendable {
    public let day: String
    public let media: String
    public var views, reach, saves, shares, likes, comments: Int?
    public init(day: String, media: String, views: Int? = nil, comments: Int? = nil) {
      (self.day, self.media, self.views, self.comments) = (day, media, views, comments)
    }
  }
  public var more: Bool
  /// Whose they are.
  public var account: String?
  /// Instagram does not let the app see views: a permission is missing.
  public var refused: Bool?
  public var days: [Day]
  /// The Facebook page's, and which page it is.
  public var pageDays: [Day]?
  public var page: String?
  /// Meta does not let the app see the page's history: read_insights is missing.
  public var pageRefused: Bool?
  public var past: [Past]?
  public var media: [Media]
  public var numbers: [Line]
  /// Pairs: an hour, counted from 1970, and how many followers were online in it.
  public var online: [[Int]]?

  public init(more: Bool = false, days: [Day] = [], media: [Media] = [], numbers: [Line] = []) {
    (self.more, self.days, self.media, self.numbers) = (more, days, media, numbers)
  }
}

/// Days as the service names them.
public enum NumberDay {
  public static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }()
  private static let style = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()

  static func name(_ date: Date) -> String { date.formatted(style) }
  static func date(_ name: String) -> Date? { try? style.parse(name) }
  static func adding(_ days: Int, to date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }
}

/// What the numbers say about a period, and the one before it.
public struct Stats: Sendable {
  public enum Period: Int, CaseIterable, Sendable {
    case week = 7, month = 30, quarter = 90
    /// From the first day that is known.
    case all = 0
  }

  /// How much was gained on each day. nil: not measured.
  public struct Series: Equatable, Sendable {
    public struct Point: Equatable, Identifiable, Sendable {
      public let date: Date
      public let value: Int?
      /// The same day of the period before. nil: not measured.
      public let before: Int?
      public var id: Date { date }
    }
    public let points: [Point]
    /// nil: nothing was measured.
    public let total: Int?
    /// nil unless every day of both periods was measured: anything less would show a rise or a fall that never was.
    public let totalBefore: Int?

    /// How much more than before, as a part of it.
    public var change: Double? {
      guard let total, let totalBefore, totalBefore > 0, total >= 0 else { return nil }
      return Double(total - totalBefore) / Double(totalBefore)
    }
  }

  public struct Best: Equatable, Identifiable, Sendable {
    public let media: AccountNumbers.Media
    /// Views in this period. nil when views are not given at all, and then the posts are in order of likes and comments.
    public let gained: Int?
    /// Since it went out.
    public let views: Int?
    public let likes, comments: Int?
    /// Comments in this period.
    public let gainedComments: Int?
    public var id: String { media.id }
  }

  public let views: Series
  public let comments: Series
  public let files: Series
  public let followers: Series
  public let best: [Best]

  /// Whole days only, so up to yesterday: a day that is not over is always behind the ones before it.
  /// `files`: when each file went out. `platform`: nil for all of them together.
  public init(_ all: AccountNumbers, files: [Date], period: Period, platform: Platform? = nil, now: Date) {
    var (numbers, files) = (all, files)
    if let platform {
      let ours = Set(all.media.filter { $0.platform == platform }.map(\.id))
      numbers.numbers.removeAll { !ours.contains($0.media) }
      numbers.days.removeAll { $0.place != platform }
      numbers.past?.removeAll { $0.platform != platform }
      if platform != .instagram { files = [] }  // only Instagram has these
    }
    let today = NumberDay.calendar.startOfDay(for: now)
    let first = [numbers.numbers.lazy.map(\.day).min(), numbers.days.lazy.map(\.day).min(), numbers.past?.lazy.map(\.day).min(), files.min().map(NumberDay.name)]
      .compactMap(\.self).min().flatMap(NumberDay.date)
    let length = period == .all ? max(7, first.map { Int((today.timeIntervalSince($0) / 86400).rounded()) } ?? 0) : period.rawValue
    let days = (0..<length * 2).map { NumberDay.adding($0 - length * 2, to: today) }
    let dayBefore = NumberDay.name(NumberDay.adding(-1, to: days[0]))

    /// `wasSeen`: a gain on the first day is that day's own only if the day before it was measured too.
    func series(_ gains: [String: Int], isMeasured: (String) -> Bool, wasSeen: (String) -> Bool) -> Series {
      let values = days.map { day -> Int? in
        let name = NumberDay.name(day)
        return isMeasured(name) ? gains[name] ?? 0 : nil
      }
      let (old, new) = (values.prefix(length), values.suffix(length))
      let isFair = !values.contains(nil) && wasSeen(dayBefore)
      let known = new.compactMap(\.self)
      return Series(
        points: zip(days.suffix(length), zip(new, old)).map {
          Series.Point(date: $0, value: $1.0, before: $1.1)
        },
        total: known.isEmpty ? nil : known.reduce(0, +), totalBefore: isFair ? old.compactMap(\.self).reduce(0, +) : nil)
    }

    let media = Dictionary(numbers.media.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    let lines = Dictionary(grouping: numbers.numbers, by: \.media).mapValues { $0.sorted { $0.day < $1.day } }

    /// Every platform on its own, and then together: each began to be measured on a day of its own. `past` is only for the
    /// days up to then. After it, a day that was missed is already in the one that came next.
    func together(_ gains: [Platform: [String: Int]], seen: [Platform: Set<String>], past: KeyPath<AccountNumbers.Past, Int?>?) -> Series {
      var (gains, seen) = (gains, seen)
      let firsts = seen.compactMapValues { $0.min() }
      for (platform, first) in firsts { gains[platform]?[first] = nil }  // nothing to be compared with, so it only counts as seen
      if let past {
        for day in numbers.past ?? [] {
          guard let count = day[keyPath: past], firsts[day.platform].map({ day.day <= $0 }) ?? true else { continue }
          gains[day.platform, default: [:]][day.day] = count
          seen[day.platform, default: []].insert(day.day)
        }
      }
      let all = gains.values.reduce(into: [:]) { $0.merge($1, uniquingKeysWith: +) }
      // A platform that came in the middle would look like a rise.
      return series(all, isMeasured: { all[$0] != nil }, wasSeen: { day in !seen.isEmpty && seen.values.allSatisfy { $0.contains(day) } })
    }

    /// What a post had when it was first seen was gained before, unless it had just gone out.
    func gained(_ count: KeyPath<AccountNumbers.Line, Int?>, canFall: Bool = false, past: KeyPath<AccountNumbers.Past, Int?>? = nil)
      -> (series: Series, byMedia: [String: [(day: String, gained: Int)]], last: [String: Int])
    {
      var gains: [Platform: [String: Int]] = [:]
      var seen: [Platform: Set<String>] = [:]
      var byMedia: [String: [(day: String, gained: Int)]] = [:]
      var latest: [String: Int] = [:]
      for (id, lines) in lines {
        let platform = media[id]?.platform ?? .instagram
        var last: Int?
        for line in lines {
          guard let number = line[keyPath: count] else { continue }
          seen[platform, default: []].insert(line.day)
          let isNew =
            last == nil
            && (media[id].flatMap { NumberDay.date(String($0.at.prefix(10))) }.flatMap { out in
              NumberDay.date(line.day).map { $0.timeIntervalSince(out) <= 86400 }
            } ?? false)
          if last != nil || isNew {
            let more = max(0, number - (last ?? 0))
            gains[platform, default: [:]][line.day, default: 0] += more
            byMedia[id, default: []].append((line.day, more))
          }
          // Comments can be deleted, and the next ones are new all the same. Views only ever grow.
          last = canFall ? number : max(number, last ?? 0)
        }
        latest[id] = last
      }
      return (together(gains, seen: seen, past: past), byMedia, latest)
    }
    let (viewed, commented) = (gained(\.views, past: \.views), gained(\.comments, canFall: true))
    (views, comments) = (viewed.series, commented.series)

    let fileDays = Dictionary(grouping: files.map(NumberDay.name), by: \.self).mapValues(\.count)
    let firstFile = fileDays.keys.min()
    let hasFiles = { (day: String) in firstFile.map { $0 <= day } ?? false }
    self.files = series(fileDays, isMeasured: hasFiles, wasSeen: { _ in true })

    var followerGains: [Platform: [String: Int]] = [:]
    var followerDays: [Platform: Set<String>] = [:]
    for (platform, days) in Dictionary(grouping: numbers.days, by: \.place) {
      var last: Int?
      for day in days.sorted(by: { $0.day < $1.day }) {
        guard let count = day.followers else { continue }
        if let last { followerGains[platform, default: [:]][day.day] = count - last }
        followerDays[platform, default: []].insert(day.day)
        last = count
      }
    }
    followers = together(followerGains, seen: followerDays, past: \.followers)

    let start = NumberDay.name(days[length])
    let latest = lines.compactMapValues(\.last)
    let newComments = commented.byMedia.mapValues { $0.filter { $0.day >= start }.map(\.gained).reduce(0, +) }
    if viewed.last.isEmpty {
      best = latest.compactMap { id, line -> Best? in
        guard let media = media[id], (line.likes ?? 0) + (line.comments ?? 0) > 0 else { return nil }
        return Best(media: media, gained: nil, views: nil, likes: line.likes, comments: line.comments, gainedComments: newComments[id])
      }.sorted { (($0.likes ?? 0) + ($0.comments ?? 0), $1.id) > (($1.likes ?? 0) + ($1.comments ?? 0), $0.id) }
    } else {
      best = viewed.last.keys.compactMap { id -> Best? in
        let days = viewed.byMedia[id] ?? []
        let gained = period == .all ? viewed.last[id] ?? 0 : days.filter { $0.day >= start }.map(\.gained).reduce(0, +)
        guard gained > 0, let media = media[id], let line = latest[id] else { return nil }
        return Best(media: media, gained: gained, views: viewed.last[id], likes: line.likes, comments: line.comments, gainedComments: newComments[id])
      }.sorted { ($0.gained ?? 0, $1.id) > ($1.gained ?? 0, $0.id) }
    }
  }
}

/// What each platform has by now, all of it and not only this period's.
public struct Totals: Equatable, Sendable {
  public struct Row: Equatable, Identifiable, Sendable {
    public let platform: Platform
    /// nil: the platform did not say.
    public let followers, views: Int?
    public let posts: Int
    public var id: Platform { platform }
  }
  public let rows: [Row]
  public var followers: Int? { Self.sum(rows.map(\.followers)) }
  public var views: Int? { Self.sum(rows.map(\.views)) }

  private static func sum(_ numbers: [Int?]) -> Int? {
    let known = numbers.compactMap(\.self)
    return known.isEmpty ? nil : known.reduce(0, +)
  }

  public init(_ all: AccountNumbers) {
    let places = Dictionary(all.media.map { ($0.id, $0.platform) }, uniquingKeysWith: { $1 })
    let lines = Dictionary(grouping: all.numbers, by: { places[$0.media] })
    let days = Dictionary(grouping: all.days, by: \.place)
    rows = Platform.allCases.compactMap { platform in
      let (lines, days) = (lines[platform] ?? [], (days[platform] ?? []).sorted { $0.day < $1.day })
      // One that was deleted is not measured any more. Two days of room, for a day when some were not answered.
      let since = lines.map(\.day).max().flatMap(NumberDay.date).map { NumberDay.name(NumberDay.adding(-2, to: $0)) } ?? ""
      let posts = Dictionary(grouping: lines.filter { $0.day >= since }, by: \.media)
      let row = Row(
        platform: platform, followers: days.last { $0.followers != nil }?.followers,
        views: days.last { $0.views != nil }?.views ?? Self.sum(posts.values.map { $0.compactMap(\.views).max() }), posts: posts.count)
      return row.followers == nil && row.views == nil && row.posts == 0 ? nil : row
    }
  }
}

/// From writing the word to having the file. A person counts once for each reel, however often they wrote.
public struct Journey: Equatable, Sendable {
  public let wrote, messaged, got: Int
  /// Who got the file, by the reel's rule.
  public let files: [UUID: Int]

  /// The same days as the numbers: up to yesterday.
  public init(_ log: [ReplyLogEntry], period: Stats.Period, now: Date) {
    struct Visit: Hashable {
      let rule: UUID
      let name: String
    }
    let today = NumberDay.calendar.startOfDay(for: now)
    let length = period == .all ? Stats.Period.quarter.rawValue : period.rawValue  // names are kept no longer
    let start = NumberDay.adding(-length, to: today)
    // The names of those from long ago are gone, so they cannot be told apart.
    let recent = log.filter { $0.at >= start && $0.at < today && $0.result != .answered }
    let visits = Dictionary(grouping: recent.filter { !$0.username.isEmpty }) {
      Visit(rule: $0.ruleID, name: $0.username)
    }.mapValues { Set($0.map(\.result)) }
    wrote = visits.count
    messaged = visits.values.count { $0 != [.failed] }
    let done = visits.filter { $0.value.contains(.fileSent) }.keys
    // Instagram did not say who pressed: someone who got the file all the same.
    let unnamed = now.timeIntervalSince(start) <= 91 * 86400 ? recent.filter { $0.username.isEmpty && $0.result == .fileSent } : []
    got = min(messaged, done.count + unnamed.count)
    files = Dictionary(grouping: done.map(\.rule) + unnamed.map(\.ruleID), by: \.self).mapValues(\.count)
  }
}

extension ReelStore {
  public func absorb(_ numbers: AccountNumbers) throws {
    try database.transaction {
      if let online = numbers.online { try set(online, for: .online) }
      let pageDays = (numbers.pageDays ?? []).map { AccountNumbers.Day(day: $0.day, followers: $0.followers, platform: .facebook) }
      for day in numbers.days + pageDays {
        try database.run(
          "INSERT OR REPLACE INTO follower_days (platform, day, followers, views) VALUES (?, ?, ?, ?)",
          [.text(day.place.rawValue), .text(day.day), SQLValue(day.followers), SQLValue(day.views)])
      }
      for day in numbers.past ?? [] {
        try database.run(
          """
          INSERT INTO past_days (platform, day, views, followers) VALUES (?, ?, ?, ?)
          ON CONFLICT (platform, day) DO UPDATE SET views = COALESCE(excluded.views, views), followers = COALESCE(excluded.followers, followers)
          """, [.text(day.platform.rawValue), .text(day.day), SQLValue(day.views), SQLValue(day.followers)])
      }
      for media in numbers.media {
        try database.run(
          "INSERT OR REPLACE INTO account_media (id, platform, caption, permalink, at) VALUES (?, ?, ?, ?, ?)",
          [.text(media.id), .text(media.platform.rawValue), .text(media.caption), .text(media.permalink), .text(media.at)])
      }
      for line in numbers.numbers {
        try database.run(
          """
          INSERT OR REPLACE INTO media_numbers (day, media, views, reach, saves, shares, likes, comments)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          """,
          [.text(line.day), .text(line.media)]
            + [line.views, line.reach, line.saves, line.shares, line.likes, line.comments].map(SQLValue.init))
      }
    }
  }

  /// Another account than the one these numbers are from? Then they go, and the service is asked from the beginning.
  public func startNumbers(for account: String?) throws -> Bool {
    guard let account else { return false }
    let known = try setting(.numbersAccount, as: String.self)
    guard known != account else { return false }
    try database.transaction {
      if known != nil {
        try forgetNumbers(where: "platform = 'instagram'")
      }
      try set([[Int]]?.none, for: .online)
      try set(account, for: .numbersAccount)
    }
    return known != nil
  }

  /// The same for another Facebook page.
  public func startNumbers(forPage page: String?) throws -> Bool {
    guard let page else { return false }
    let known = try setting(.numbersPage, as: String.self)
    guard known != page else { return false }
    // What is here from before pages were told apart may be of any page.
    try database.transaction {
      try forgetNumbers(where: "platform = 'facebook'")
      try set(page, for: .numbersPage)
    }
    return true
  }

  private func forgetNumbers(where which: String) throws {
    for table in ["follower_days", "past_days"] { try database.execute("DELETE FROM \(table) WHERE \(which)") }
    try database.execute("DELETE FROM media_numbers WHERE media IN (SELECT id FROM account_media WHERE \(which))")
    try database.execute("DELETE FROM account_media WHERE \(which)")
  }

  /// YouTube is asked from this Mac, four times a day at most. Another channel's numbers take the place of the last one's.
  public func isTimeForYouTube(_ channel: String, at now: Date) throws -> Bool {
    let (known, last) = (try setting(.numbersChannel, as: String.self), try setting(.numbersChannelAt, as: Date.self))
    return known != channel || last.map { abs(now.timeIntervalSince($0)) >= 6 * 3600 } ?? true
  }

  public func absorbYouTube(_ numbers: AccountNumbers, of channel: String, at now: Date) throws {
    try database.transaction {
      if try setting(.numbersChannel, as: String.self) != channel { try forgetNumbers(where: "platform = 'youtube'") }
      try set(channel, for: .numbersChannel)
      try set(now, for: .numbersChannelAt)
    }
    try absorb(numbers)
  }

  /// The last day of the channel's history that is here.
  public func lastPastDay(_ platform: Platform) throws -> String? {
    try database.query("SELECT MAX(day) FROM past_days WHERE platform = ?", [.text(platform.rawValue)]) { $0.text(0) }.first.flatMap(\.self)
  }

  /// The day to ask the service from: the last one it gave, which may not have been over.
  public func lastNumberDay() throws -> String {
    try database.query("SELECT MAX(day) FROM media_numbers WHERE media NOT IN (SELECT id FROM account_media WHERE platform = 'youtube')") { $0.text(0) }.first.flatMap(\.self) ?? "2026-01-01"
  }

  /// shortcut: all of them at once, fine for some hundreds of posts over a few years. After that old days want adding up.
  public func numbers(at now: Date) throws -> AccountNumbers {
    var all = AccountNumbers(
      days: try database.query("SELECT day, followers, platform, views FROM follower_days ORDER BY day") {
        AccountNumbers.Day(
          day: try $0.requiredText(0), followers: $0.optionalInteger(1), platform: $0.text(2).flatMap(Platform.init(rawValue:)), views: $0.optionalInteger(3))
      },
      media: try database.query("SELECT id, platform, caption, permalink, at FROM account_media") { row in
        Platform(rawValue: try row.requiredText(1)).map {
          AccountNumbers.Media(
            id: row.text(0) ?? "", platform: $0, caption: row.text(2) ?? "", permalink: row.text(3) ?? "",
            at: row.text(4) ?? "")
        }
      }.compactMap(\.self),
      numbers: try database.query(
        """
        SELECT day, media, views, reach, saves, shares, likes, comments FROM media_numbers ORDER BY day
        """
      ) { row in
        var line = AccountNumbers.Line(
          day: try row.requiredText(0), media: try row.requiredText(1), views: row.optionalInteger(2),
          comments: row.optionalInteger(7))
        (line.reach, line.saves, line.shares, line.likes) =
          (row.optionalInteger(3), row.optionalInteger(4), row.optionalInteger(5), row.optionalInteger(6))
        return line
      })
    all.past = try database.query("SELECT platform, day, views, followers FROM past_days ORDER BY day") { row in
      Platform(rawValue: try row.requiredText(0)).map {
        AccountNumbers.Past(platform: $0, day: row.text(1) ?? "", views: row.optionalInteger(2), followers: row.optionalInteger(3))
      }
    }.compactMap(\.self)
    all.online = try setting(.online, as: [[Int]].self)
    return all
  }

  public func filesSent(since: Date) throws -> [Date] {
    try database.query(
      "SELECT at FROM reply_log WHERE result = 'file_sent' AND at >= ?", [.text(StoredDate.text(since))]
    ) { $0.text(0).flatMap { try? StoredDate.date($0) } }.compactMap(\.self)
  }
}
