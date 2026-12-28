import Foundation

/// How a post did beside the others on its platform: 2 is twice the usual views.
struct Scored {
  let media: AccountNumbers.Media
  let out: Date
  let last: AccountNumbers.Line
  let views: Int
  let times: Double

  /// Only posts that had three days to be seen: a new one always looks weak.
  static func all(_ numbers: AccountNumbers, now: Date) -> [Scored] {
    let lines = Dictionary(grouping: numbers.numbers, by: \.media)
    let posts = numbers.media.compactMap { media -> (AccountNumbers.Media, Date, AccountNumbers.Line, Int)? in
      guard let out = try? StoredDate.date(media.at), now.timeIntervalSince(out) >= 3 * 86400,
        let sorted = lines[media.id]?.sorted(by: { $0.day < $1.day }), let last = sorted.last,
        let views = sorted.compactMap(\.views).max(), views > 0
      else { return nil }
      return (media, out, last, views)
    }
    let usual = Dictionary(grouping: posts, by: \.0.platform).mapValues { median($0.map { Double($0.3) }) }
    return posts.map { Scored(media: $0.0, out: $0.1, last: $0.2, views: $0.3, times: Double($0.3) / (usual[$0.0.platform] ?? 1)) }
  }
}

func median(_ values: [Double]) -> Double {
  let sorted = values.sorted()
  guard !sorted.isEmpty else { return 0 }
  let middle = sorted.count / 2
  return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
}

/// When this account's own reels did best. It says so only when the difference is more than chance.
public struct BestTime: Equatable, Sendable {
  public enum Part: Int, CaseIterable, Sendable {
    case late, morning, noon, evening, night

    static func at(_ hour: Int) -> Part {
      switch hour {
      case 6..<12: .morning
      case 12..<16: .noon
      case 16..<20: .evening
      case 20...: .night
      default: .late
      }
    }
    /// A good hour inside it.
    var hour: Int { [.late: 1, .morning: 9, .noon: 13, .evening: 18, .night: 21][self]! }
  }
  public struct Row<Key: Hashable & Sendable>: Equatable, Sendable {
    public let key: Key
    public let times: Double
    public let count: Int
  }
  public enum Verdict: Equatable, Sendable { case few, same, clear }

  static let enough = 12, inEach = 3, margin = 1.3
  public let reels: Int
  /// 1 is Sunday, as in `Calendar`. Best first.
  public let days: [Row<Int>]
  public let parts: [Row<Part>]
  public let bestDay: Int?
  public let bestPart: Part?

  public var verdict: Verdict { reels < Self.enough ? .few : bestDay == nil && bestPart == nil ? .same : .clear }

  public init(_ numbers: AccountNumbers, now: Date, calendar: Calendar = .current) {
    struct Reel: Hashable {
      let hour, day, part: Int
    }
    // The same hour is the same reel on two platforms, whatever their captions say: one choice of time, not two.
    let reels = Dictionary(grouping: Scored.all(numbers, now: now)) { post in
      Reel(
        hour: Int(post.out.timeIntervalSince1970 / 3600), day: calendar.component(.weekday, from: post.out),
        part: Part.at(calendar.component(.hour, from: post.out)).rawValue)
    }.mapValues { median($0.map(\.times)) }.sorted { $0.key.hour < $1.key.hour }

    func rows<Key: Hashable>(_ key: (Reel) -> Key) -> (rows: [Row<Key>], best: Key?) {
      let groups = Dictionary(grouping: reels, by: { key($0.key) }).mapValues { $0.map(\.value) }.filter { $0.value.count >= Self.inEach }
      let rows = groups.map { Row(key: $0.key, times: median($0.value), count: $0.value.count) }
        .sorted { ($0.times, $0.count) > ($1.times, $1.count) }
      guard reels.count >= Self.enough, rows.count > 1, rows[0].times >= rows[1].times * Self.margin else { return (rows, nil) }
      // Two lucky reels can lift the middle of a few. Three in four of them have to be better than what comes next.
      let better = groups[rows[0].key]!.filter { $0 > rows[1].times }.count
      guard Double(better) >= Double(rows[0].count) * 0.75, Self.isMoreThanChance(reels.map { (key($0.key), $0.value) }) else { return (rows, nil) }
      return (rows, rows[0].key)
    }
    self.reels = reels.count
    (days, bestDay) = rows(\.day)
    (parts, bestPart) = rows { Part(rawValue: $0.part)! }
  }

  /// Deals the same views out to the same times again and again. A real best time stands out more than nearly all of them:
  /// with a day and a part looked at together, one account in twenty is told something that is only luck.
  private static func isMoreThanChance<Key: Hashable>(_ reels: [(Key, Double)]) -> Bool {
    let keys = reels.map(\.0)
    var scores = reels.map { log(max($0.1, 0.01)) }
    let middle = scores.reduce(0, +) / Double(scores.count)
    func stands() -> Double {
      var sums: [Key: (sum: Double, count: Int)] = [:]
      for (key, score) in zip(keys, scores) { sums[key, default: (0, 0)] = ((sums[key]?.sum ?? 0) + score - middle, (sums[key]?.count ?? 0) + 1) }
      return sums.values.filter { $0.count >= inEach }.map { $0.sum / Double($0.count).squareRoot() }.max() ?? 0
    }
    let real = stands()
    var random = Dice(state: 7)  // always the same, so the page does not change its mind
    let luckier = (0..<400).count { _ in
      scores.shuffle(using: &random)
      return stands() >= real
    }
    return luckier < 10
  }

  struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
  }

  /// The next time it comes round. nil when no part of the day is clearly better: a day alone has no hour in it.
  public func next(after now: Date, calendar: Calendar = .current) -> Date? {
    guard let bestPart else { return nil }
    let today = calendar.startOfDay(for: now)
    return (0..<9).lazy.compactMap { ahead -> Date? in
      guard let day = calendar.date(byAdding: .day, value: ahead, to: today) else { return nil }
      if let bestDay, calendar.component(.weekday, from: day) != bestDay { return nil }
      let time = calendar.date(bySettingHour: bestPart.hour, minute: 0, second: 0, of: day)
      return time.flatMap { $0.timeIntervalSince(now) > 1800 ? $0 : nil }
    }.first
  }
}

/// What worked and what did not, against the account's own usual.
public struct Audit: Equatable, Sendable {
  public struct Item: Equatable, Identifiable, Sendable {
    public let media: AccountNumbers.Media
    public let views: Int
    /// 2: twice the usual.
    public let times: Double
    public var id: String { media.id }
  }
  public enum Finding: Equatable, Sendable {
    /// Many saw it, and few sent it to someone.
    case seenNotSent(count: Int, like: Item)
    /// Sent, or kept, more than any other for each one who saw it.
    case mostSent(Item)
    case mostSaved(Item)
  }
  public let count: Int
  public let top, bottom: [Item]
  public let findings: [Finding]

  public init(_ numbers: AccountNumbers, now: Date) {
    let posts = Scored.all(numbers, now: now).sorted { ($0.times, $0.media.id) > ($1.times, $1.media.id) }
    let item = { (post: Scored) in Item(media: post.media, views: post.views, times: post.times) }
    count = posts.count
    top = posts.prefix(5).map(item)
    bottom = posts.count >= 10 ? posts.suffix(5).reversed().map(item) : []

    func rated(_ number: KeyPath<AccountNumbers.Line, Int?>) -> [(post: Scored, rate: Double)] {
      posts.compactMap { post in
        guard let count = post.last[keyPath: number], let reach = post.last.reach, reach >= 100 else { return nil }
        return (post, Double(count) / Double(reach))
      }
    }
    var found: [Finding] = []
    let sent = rated(\.shares)
    if sent.count >= 5 {
      let usual = median(sent.map(\.rate))
      let hollow = sent.filter { $0.post.times >= 1.5 && $0.rate < usual / 2 }
      if let first = hollow.first { found.append(.seenNotSent(count: hollow.count, like: item(first.post))) }
      if let best = sent.max(by: { $0.rate < $1.rate }), best.rate > 0 { found.append(.mostSent(item(best.post))) }
    }
    let saved = rated(\.saves)
    if saved.count >= 5, let best = saved.max(by: { $0.rate < $1.rate }), best.rate > 0 { found.append(.mostSaved(item(best.post))) }
    findings = found
  }

  /// For the assistant: posts and totals only. No names of people, and no keys.
  public static func summary(_ numbers: AccountNumbers, now: Date) -> String {
    let posts = Scored.all(numbers, now: now).sorted { $0.out > $1.out }.prefix(40)
    let lines = posts.map { post in
      let title = post.media.caption.split(whereSeparator: \.isNewline).first.map { String($0.prefix(90)) } ?? "-"
      func number(_ name: String, _ value: Int?) -> String? { value.map { "\(name) \($0)" } }
      return ([
        "\(post.media.at.prefix(16)) \(post.media.platform.rawValue)", "views \(post.views)", String(format: "%.1fx", post.times),
        number("reach", post.last.reach), number("comments", post.last.comments), number("shares", post.last.shares),
        number("saves", post.last.saves), title,
      ] as [String?]).compactMap(\.self).joined(separator: " | ")
    }
    let followers = numbers.days.last { $0.followers != nil && $0.place == .instagram }?.followers.map { "followers \($0)\n" } ?? ""
    return followers + lines.joined(separator: "\n")
  }
}

/// How many followers are online, by the user's own day and hour.
public struct OnlineHours: Equatable, Sendable {
  /// Seven days from Sunday, 24 hours each. nil: not measured.
  public let grid: [[Double?]]
  public let most: Double
  /// 1 is Sunday.
  public let peak: (day: Int, hour: Int)

  /// nil until a whole week is known.
  public init?(_ hours: [[Int]], calendar: Calendar = .current) {
    var sums = Array(repeating: Array(repeating: (sum: 0, count: 0), count: 24), count: 7)
    for pair in hours where pair.count == 2 {
      let parts = calendar.dateComponents([.weekday, .hour], from: Date(timeIntervalSince1970: Double(pair[0]) * 3600))
      guard let day = parts.weekday, let hour = parts.hour else { continue }
      sums[day - 1][hour] = (sums[day - 1][hour].sum + pair[1], sums[day - 1][hour].count + 1)
    }
    grid = sums.map { $0.map { $0.count == 0 ? nil : Double($0.sum) / Double($0.count) } }
    guard grid.joined().count(where: { $0 != nil }) >= 150 else { return nil }
    var best = (day: 1, hour: 0, value: 0.0)
    for (day, row) in grid.enumerated() {
      for (hour, value) in row.enumerated() { if let value, value > best.value { best = (day + 1, hour, value) } }
    }
    guard best.value > 0 else { return nil }
    (most, peak) = (best.value, (best.day, best.hour))
  }

  public static func == (a: Self, b: Self) -> Bool { a.grid == b.grid }
}

/// Times for many reels at once: the same hour, every so many days.
public enum Batch {
  public static func dates(from start: Date, everyDays: Int, count: Int, calendar: Calendar = .current) -> [Date] {
    (0..<count).compactMap { calendar.date(byAdding: .day, value: $0 * everyDays, to: start) }
  }
}

/// A reel that is only an idea.
public struct Idea: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var title: String
  /// The user's own day, "2026-12-27". nil: some time.
  public var day: String?
  public var isDone: Bool
  public let createdAt: Date

  public init(id: UUID = UUID(), title: String, day: String? = nil, isDone: Bool = false, createdAt: Date = .now) {
    (self.id, self.title, self.day, self.isDone, self.createdAt) = (id, title, day, isDone, createdAt.wholeMilliseconds)
  }

  public static func name(of date: Date, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
  }
}

extension ReelStore {
  /// What is still to do first, by day, then the newest.
  public func ideas() throws -> [Idea] {
    try database.query("SELECT id, title, day, done, created_at FROM ideas ORDER BY done, day IS NULL, day, created_at DESC") { row in
      try Idea(
        id: StoredID.uuid(row.requiredText(0)), title: row.requiredText(1), day: row.text(2), isDone: row.integer(3) == 1,
        createdAt: StoredDate.date(row.requiredText(4)))
    }
  }

  public func save(_ idea: Idea) throws {
    try database.run(
      """
      INSERT INTO ideas (id, title, day, done, created_at) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET title = excluded.title, day = excluded.day, done = excluded.done
      """,
      [
        .text(idea.id.uuidString), .text(idea.title), SQLValue(idea.day), .integer(idea.isDone ? 1 : 0),
        .text(StoredDate.text(idea.createdAt)),
      ])
  }

  /// Only if it is still there.
  public func finishIdea(_ id: UUID) throws { try database.run("UPDATE ideas SET done = 1 WHERE id = ?", [.text(id.uuidString)]) }

  public func deleteIdea(_ id: UUID) throws { try database.run("DELETE FROM ideas WHERE id = ?", [.text(id.uuidString)]) }
}
