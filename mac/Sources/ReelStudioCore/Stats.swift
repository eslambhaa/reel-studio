import Foundation

/// The numbers as the service gives them. A day is "2026-12-27", in UTC.
public struct AccountNumbers: Codable, Equatable, Sendable {
  public struct Day: Codable, Equatable, Sendable {
    public let day: String
    public let followers: Int?
    public init(day: String, followers: Int?) { (self.day, self.followers) = (day, followers) }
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
  public var days: [Day]
  public var media: [Media]
  public var numbers: [Line]

  public init(more: Bool = false, days: [Day] = [], media: [Media] = [], numbers: [Line] = []) {
    (self.more, self.days, self.media, self.numbers) = (more, days, media, numbers)
  }
}

/// Days as the service names them.
enum NumberDay {
  static let calendar: Calendar = {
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
  public enum Period: Int, CaseIterable, Sendable { case week = 7, month = 30, quarter = 90 }

  /// How much was gained on each day. nil: not measured.
  public struct Series: Equatable, Sendable {
    public struct Point: Equatable, Identifiable, Sendable {
      public let date: Date
      public let value: Int?
      /// The same day of the period before. nil unless all of it was measured.
      public let before: Int?
      public var id: Date { date }
    }
    public let points: [Point]
    /// nil: nothing was measured.
    public let total: Int?
    public let totalBefore: Int?

    /// How much more than before, as a part of it. nil when there is nothing fair to compare with.
    public var change: Double? {
      guard let total, let totalBefore, totalBefore > 0 else { return nil }
      return Double(total - totalBefore) / Double(totalBefore)
    }
  }

  public struct Best: Equatable, Identifiable, Sendable {
    public let media: AccountNumbers.Media
    /// In this period.
    public let gained: Int
    /// Since it went out.
    public let views: Int
    public let likes, comments: Int?
    public var id: String { media.id }
  }

  public let views: Series
  public let files: Series
  public let followers: Series
  public let best: [Best]

  /// `files`: when each file went out.
  public init(_ numbers: AccountNumbers, files: [Date], period: Period, now: Date) {
    let today = NumberDay.calendar.startOfDay(for: now)
    let days = (0..<period.rawValue * 2).map { NumberDay.adding($0 - period.rawValue * 2 + 1, to: today) }

    func series(_ gains: [String: Int], measuredFrom first: String?, isMeasured: (String) -> Bool) -> Series {
      let values = days.map { day -> Int? in
        let name = NumberDay.name(day)
        return isMeasured(name) ? gains[name] ?? 0 : nil
      }
      let (old, new) = (values.prefix(period.rawValue), values.suffix(period.rawValue))
      // A period that was only partly measured would make this one look better than it is.
      let isFair = first.map { $0 <= NumberDay.name(days[0]) } ?? false
      let known = new.compactMap(\.self)
      return Series(
        points: zip(days.suffix(period.rawValue), zip(new, old)).map {
          Series.Point(date: $0, value: $1.0, before: isFair ? $1.1 : nil)
        },
        total: known.isEmpty ? nil : known.reduce(0, +), totalBefore: isFair ? old.compactMap(\.self).reduce(0, +) : nil)
    }

    // Views. What a post had when it was first seen was gained before, unless it is new itself.
    let media = Dictionary(numbers.media.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    var gains: [String: Int] = [:]
    var byMedia: [String: [(day: String, gained: Int)]] = [:]
    var measured: Set<String> = []
    let firstDay = numbers.numbers.lazy.filter { $0.views != nil }.map(\.day).min()
    for (id, lines) in Dictionary(grouping: numbers.numbers, by: \.media) {
      var last: Int?
      for line in lines.sorted(by: { $0.day < $1.day }) {
        guard let views = line.views else { continue }
        let isNew = last == nil && (media[id].map { String($0.at.prefix(10)) >= (firstDay ?? "") } ?? false)
        if last != nil || isNew {
          let gained = max(0, views - (last ?? 0))
          gains[line.day, default: 0] += gained
          byMedia[id, default: []].append((line.day, gained))
          measured.insert(line.day)
        }
        last = max(views, last ?? 0)
      }
    }
    // The first day has nothing to be compared with, so gains start from the day after.
    let second = firstDay.flatMap(NumberDay.date).map { NumberDay.name(NumberDay.adding(1, to: $0)) }
    views = series(gains, measuredFrom: second, isMeasured: measured.contains)

    let fileDays = Dictionary(grouping: files.map(NumberDay.name), by: \.self).mapValues(\.count)
    let firstFile = fileDays.keys.min()
    self.files = series(fileDays, measuredFrom: firstFile) { day in firstFile.map { $0 <= day } ?? false }

    var followerGains: [String: Int] = [:]
    var lastFollowers: Int?
    for day in numbers.days.sorted(by: { $0.day < $1.day }) {
      guard let count = day.followers else { continue }
      if let lastFollowers { followerGains[day.day] = count - lastFollowers }
      lastFollowers = count
    }
    followers = series(followerGains, measuredFrom: followerGains.keys.min()) { followerGains[$0] != nil }

    let start = NumberDay.name(days[period.rawValue])
    let latest = Dictionary(grouping: numbers.numbers, by: \.media).compactMapValues { $0.max { $0.day < $1.day } }
    best = byMedia.compactMap { id, days -> Best? in
      let gained = days.filter { $0.day >= start }.map(\.gained).reduce(0, +)
      guard gained > 0, let media = media[id], let line = latest[id] else { return nil }
      return Best(media: media, gained: gained, views: line.views ?? gained, likes: line.likes, comments: line.comments)
    }.sorted { ($0.gained, $1.id) > ($1.gained, $0.id) }
  }
}

extension ReelStore {
  public func absorb(_ numbers: AccountNumbers) throws {
    try database.transaction {
      for day in numbers.days {
        try database.run(
          "INSERT OR REPLACE INTO account_days (day, followers) VALUES (?, ?)", [.text(day.day), SQLValue(day.followers)])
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

  /// The day to ask the service from: the last one it gave, which may not have been over.
  public func lastNumberDay() throws -> String {
    try database.query("SELECT MAX(day) FROM media_numbers") { $0.text(0) }.first.flatMap(\.self) ?? "2026-01-01"
  }

  /// Enough for the longest period, the one before it, and the day before that.
  public func numbers(at now: Date) throws -> AccountNumbers {
    let since = NumberDay.name(NumberDay.adding(-Stats.Period.quarter.rawValue * 2 - 1, to: now))
    return AccountNumbers(
      days: try database.query("SELECT day, followers FROM account_days WHERE day >= ? ORDER BY day", [.text(since)]) {
        AccountNumbers.Day(day: try $0.requiredText(0), followers: $0.optionalInteger(1))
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
        SELECT day, media, views, reach, saves, shares, likes, comments FROM media_numbers WHERE day >= ? ORDER BY day
        """, [.text(since)]
      ) { row in
        var line = AccountNumbers.Line(
          day: try row.requiredText(0), media: try row.requiredText(1), views: row.optionalInteger(2),
          comments: row.optionalInteger(7))
        (line.reach, line.saves, line.shares, line.likes) =
          (row.optionalInteger(3), row.optionalInteger(4), row.optionalInteger(5), row.optionalInteger(6))
        return line
      })
  }

  public func filesSent(since: Date) throws -> [Date] {
    try database.query(
      "SELECT at FROM reply_log WHERE result = 'file_sent' AND at >= ?", [.text(StoredDate.text(since))]
    ) { $0.text(0).flatMap { try? StoredDate.date($0) } }.compactMap(\.self)
  }
}
