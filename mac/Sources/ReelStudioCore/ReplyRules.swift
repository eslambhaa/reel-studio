import Foundation

/// A word, and the file that goes to whoever comments with it: on a reel of the app, or on an older post.
public struct ReplyRule: Identifiable, Equatable, Sendable {
  public static let longestKeyword = 50

  /// The numbers are in the database.
  public enum Answers: Int, CaseIterable, Sendable {
    case word = 0, any = 1
    /// The word, or one like it. See `WordMatch`.
    case similar = 2

    init(stored: Int64) { self = Answers(rawValue: Int(stored)) ?? .word }
    /// An older service would take it for the word alone.
    public var neededService: Int { switch self { case .word: 0; case .any: 8; case .similar: 20 } }
  }

  /// The reel's own, when it is a reel of the app.
  public let id: UUID
  public var title: String
  /// Can be empty when every comment is answered.
  public var keyword: String
  /// What a comment has to say.
  public var answers: Answers
  public var answersAll: Bool { answers == .any }
  public var link: URL
  public var followersOnly: Bool
  public var isOn: Bool
  /// Comments from before this are left alone.
  public let since: Date
  /// Instagram's numbers for the posts it answers on. Empty until the reel is out.
  public let mediaIDs: [String]
  /// YouTube's, known from when the upload ended: before its time, so that this Mac can be off by then.
  public var videoIDs: [String]
  /// Facebook's, on the user's page.
  public var pageIDs: [String]

  public init(
    id: UUID = UUID(), title: String, keyword: String, answers: Answers = .word, link: URL, followersOnly: Bool = true, isOn: Bool = true,
    since: Date = .now, mediaIDs: [String], videoIDs: [String] = [], pageIDs: [String] = []
  ) {
    (self.id, self.title, self.keyword, self.link) = (id, title, keyword, link)
    self.answers = answers
    (self.followersOnly, self.isOn, self.mediaIDs, self.videoIDs, self.pageIDs) = (followersOnly, isOn, mediaIDs, videoIDs, pageIDs)
    self.since = since.wholeMilliseconds
  }

  /// An older post is on one platform. nil: Instagram, or more than one.
  public var onlyPlatform: Platform? {
    guard mediaIDs.isEmpty, videoIDs.isEmpty != pageIDs.isEmpty else { return nil }
    return pageIDs.isEmpty ? .youtube : .facebook
  }

  public static func isGood(keyword: String) -> Bool {
    let word = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    return !word.isEmpty && word.unicodeScalars.count <= longestKeyword
  }

  public static func isGood(keyword: String, answersAll: Bool) -> Bool {
    isGood(keyword: keyword) || (answersAll && keyword.allSatisfy(\.isWhitespace))
  }
}

/// What the replies say. One set for every reel.
public struct ReplyTexts: Codable, Equatable, Sendable {
  public static let mostPublicReplies = 5

  /// One is picked each time. Empty: no reply under the comment.
  public var publicReplies = ["بعتلك رسالة خاصة"]
  public var opening = "أهلا بيك. اضغط على الزرار والملف يوصلك هنا."
  public var openingButton = "ابعتلي الملف"
  public var gate = "الملف للمتابعين بس. تابع الحساب، وبعدها اضغط تاني."
  public var gateButton = "تابعت"
  public var final = "اتفضل الملف."
  public var finalButton = "افتح الملف"
  /// More buttons under the file's own, the same for every reel.
  public var extraButtons: [ExtraButton] = []

  /// Meta takes three in one message.
  public static let mostExtraButtons = 2

  public struct ExtraButton: Codable, Equatable, Sendable {
    public var title: String
    /// As it was typed.
    public var link: String
    public init(title: String, link: String) { (self.title, self.link) = (title, link) }
  }

  public init() {}

  private enum Key: String, CodingKey { case publicReplies, opening, openingButton, gate, gateButton, final, finalButton, extraButtons }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: Key.self)
    publicReplies = try values.decode([String].self, forKey: .publicReplies)
    opening = try values.decode(String.self, forKey: .opening)
    openingButton = try values.decode(String.self, forKey: .openingButton)
    gate = try values.decode(String.self, forKey: .gate)
    gateButton = try values.decode(String.self, forKey: .gateButton)
    final = try values.decode(String.self, forKey: .final)
    finalButton = try values.decode(String.self, forKey: .finalButton)
    extraButtons = try values.decodeIfPresent([ExtraButton].self, forKey: .extraButtons) ?? []
  }

  /// The other buttons are not said when there are none.
  public func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: Key.self)
    try values.encode(publicReplies, forKey: .publicReplies)
    try values.encode(opening, forKey: .opening)
    try values.encode(openingButton, forKey: .openingButton)
    try values.encode(gate, forKey: .gate)
    try values.encode(gateButton, forKey: .gateButton)
    try values.encode(final, forKey: .final)
    try values.encode(finalButton, forKey: .finalButton)
    if !extraButtons.isEmpty { try values.encode(extraButtons, forKey: .extraButtons) }
  }

  /// An Enter at the end of the field is not a reply.
  private var saidUnderComments: [String] { publicReplies.filter { !$0.allSatisfy(\.isWhitespace) } }

  /// With whole addresses, as the service takes them.
  var asSent: ReplyTexts {
    var texts = self
    texts.publicReplies = saidUnderComments
    texts.extraButtons = extraButtons.compactMap { button in
      ReplyLink.parse(button.link).map { ExtraButton(title: button.title.trimmingCharacters(in: .whitespacesAndNewlines), link: $0.absoluteString) }
    }
    return texts
  }

  public enum Part: String, CaseIterable, Sendable {
    case publicReplies, opening, openingButton, gate, gateButton, final, finalButton

    /// Instagram's limits. Shared with the service in shared/cases/replies.json.
    public var longest: Int {
      switch self {
      case .publicReplies: 300
      case .opening, .gate, .final: 640
      case .openingButton, .gateButton, .finalButton: 20
      }
    }
  }

  public subscript(part: Part) -> [String] {
    switch part {
    case .publicReplies: publicReplies
    case .opening: [opening]
    case .openingButton: [openingButton]
    case .gate: [gate]
    case .gateButton: [gateButton]
    case .final: [final]
    case .finalButton: [finalButton]
    }
  }

  public enum Problem: Hashable, Sendable { case empty(Part), tooLong(Part), tooManyPublicReplies, badButton(Int), tooManyButtons }

  public var problems: [Problem] {
    var found: [Problem] = saidUnderComments.count > Self.mostPublicReplies ? [.tooManyPublicReplies] : []
    for part in Part.allCases {
      if part != .publicReplies, self[part].contains(where: { $0.allSatisfy(\.isWhitespace) }) { found.append(.empty(part)) }
      if self[part].contains(where: { $0.unicodeScalars.count > part.longest }) { found.append(.tooLong(part)) }
    }
    if extraButtons.count > Self.mostExtraButtons { return found + [.tooManyButtons] }
    for (n, button) in extraButtons.enumerated() {
      let isGood = !button.title.allSatisfy(\.isWhitespace) && button.title.unicodeScalars.count <= Part.finalButton.longest && ReplyLink.parse(button.link) != nil
      if !isGood { found.append(.badButton(n)) }
    }
    return found
  }
}

/// What the service answers by itself besides comments with a word. Both start off: they speak to people in the
/// customer's name.
public struct AutoReplies: Codable, Equatable, Sendable {
  /// The word in a private message brings the file too.
  public var messages = false
  /// A comment without any word gets one of these under it.
  public var comments = false
  public var commentReplies = ["نورتنا", "تسلم", "شكرًا ليك"]
  /// Older comments are left alone.
  public var since = "2026-01-01T00:00:00.000Z"

  public init() {}

  public mutating func turnOnComments(at now: Date) { (comments, since) = (true, StoredDate.text(now)) }

  public var isGood: Bool {
    (1...ReplyTexts.mostPublicReplies).contains(commentReplies.count)
      && commentReplies.allSatisfy { !$0.allSatisfy(\.isWhitespace) && $0.unicodeScalars.count <= ReplyTexts.Part.publicReplies.longest }
  }
}

/// The whole list, as the service takes it.
public struct RulesPayload: Codable, Equatable, Sendable {
  public struct Line: Codable, Equatable, Sendable {
    public let id: UUID
    public let on: Bool
    public let keyword: String
    /// Every comment. Not said when it is not so.
    public var any: Bool?
    /// A word like it too. Not said when it is not so.
    public var like: Bool?
    public let link: String
    public let followersOnly: Bool
    public let since: String
    public let mediaIds: [String]
    /// Not said when there are none.
    public var videoIds, pageIds: [String]?
  }

  public let texts: ReplyTexts
  public let auto: AutoReplies
  public let reels: [Line]

  /// The most the service takes.
  public static let most = 1000

  /// `asksToFollow`: false sends the file to everyone, whatever was chosen for each reel.
  /// Leaves out what the service would refuse, and past the most it takes, the ones turned off and then the oldest.
  public init(texts: ReplyTexts, auto: AutoReplies = AutoReplies(), rules: [ReplyRule], asksToFollow: Bool = true) {
    (self.texts, self.auto) = (texts.asSent, auto)
    let first = rules.enumerated().sorted { ($0.element.isOn ? 0 : 1, $0.offset) < ($1.element.isOn ? 0 : 1, $1.offset) }
    reels = first.map(\.element).compactMap { rule in
      guard ReplyRule.isGood(keyword: rule.keyword, answersAll: rule.answersAll), let link = ReplyLink.parse(rule.link.absoluteString) else {
        return nil
      }
      return Line(
        id: rule.id, on: rule.isOn, keyword: rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines),
        any: rule.answersAll ? true : nil, like: rule.answers == .similar ? true : nil, link: link.absoluteString, followersOnly: rule.followersOnly && asksToFollow, since: StoredDate.text(rule.since),
        mediaIds: rule.mediaIDs, videoIds: rule.videoIDs.isEmpty ? nil : rule.videoIDs,
        pageIds: rule.pageIDs.isEmpty ? nil : rule.pageIDs)
    }.prefix(Self.most).map(\.self)
  }
}

/// What the service last took.
public struct SentRules: Codable, Equatable, Sendable {
  public let rules: RulesPayload
  public let refused: Set<UUID>

  public init(rules: RulesPayload, refused: Set<UUID>) { (self.rules, self.refused) = (rules, refused) }
}

public enum ReplyResult: String, Codable, Sendable {
  case sent, failed
  /// One of the customer's own answers, under a comment without a word.
  case answered
  case askedToFollow = "asked_to_follow"
  case fileSent = "file_sent"
}

/// One thing the service did.
public struct ReplyLogEntry: Identifiable, Equatable, Sendable {
  public let id: Int
  public let ruleID: UUID
  public let username: String
  public let comment: String
  public let result: ReplyResult
  public let at: Date

  public init(id: Int, ruleID: UUID, username: String, comment: String, result: ReplyResult, at: Date) {
    (self.id, self.ruleID, self.username, self.comment, self.result) = (id, ruleID, username, comment, result)
    self.at = at.wholeMilliseconds
  }
}

public enum SettingKey: String, Sendable {
  case replyTexts, autoReplies
  /// Whether anyone is asked to follow before the file. None saved: yes.
  case asksToFollow
  /// Where the customer's service answers.
  case serviceAddress
  /// The rules the service last said it took.
  case sentRules
  /// Which database the service had the last time.
  case serviceStore
  /// How far the setup got.
  case setup
  /// Whose numbers are kept here.
  case numbersAccount
  /// The Facebook page whose numbers are kept here.
  case numbersPage
  /// The channel whose numbers are kept here, and when they were last asked for.
  case numbersChannel, numbersChannelAt
  /// When followers are online.
  case online
  /// Which account each platform is connected to, by its number there.
  case accounts
  /// The reels the user already shared as a story.
  case storiesDone
}

extension ReelStore {
  /// The app's reels first, newest first, then the older posts.
  public func replyRules() throws -> [ReplyRule] {
    let reels = try database.query(
      """
      SELECT r.id, r.title, COALESCE(r.reply_keyword, ''), r.reply_link, r.followers_only, r.replies_on, r.created_at, p.external_id, r.answers_all
      FROM reels r LEFT JOIN posts p ON p.reel_id = r.id AND p.platform = 'instagram' AND p.status = 'published'
      WHERE (r.reply_keyword IS NOT NULL OR r.answers_all) AND r.reply_link IS NOT NULL ORDER BY r.created_at DESC, r.id
      """, read: Self.rule)
    let old = try database.query(
      """
      SELECT id, title, keyword, link, followers_only, is_on, created_at, media_id, answers_all, platform
      FROM old_posts ORDER BY created_at DESC, id
      """
    ) { row in
      let rule = Self.rule(row)
      let platform = row.text(9).flatMap(Platform.init(rawValue:)) ?? .instagram
      guard platform != .instagram, let rule else { return rule }
      return ReplyRule(
        id: rule.id, title: rule.title, keyword: rule.keyword, answers: rule.answers, link: rule.link, followersOnly: rule.followersOnly,
        isOn: rule.isOn, since: rule.since, mediaIDs: [], videoIDs: platform == .youtube ? rule.mediaIDs : [],
        pageIDs: platform == .facebook ? rule.mediaIDs : [])
    }
    let videos = try database.query("SELECT p.reel_id, u.value FROM youtube_uploads u JOIN posts p ON p.id = u.post_id") { row in
      (row.text(0), row.text(1).flatMap { try? JSONDecoder().decode(YouTubeUpload.self, from: Data($0.utf8)) }?.videoID)
    }
    let pages = try database.query(
      "SELECT reel_id, external_id FROM posts WHERE platform = 'facebook' AND status = 'published' AND external_id IS NOT NULL"
    ) { ($0.text(0), $0.text(1)) }
    return reels.compactMap(\.self).map { rule in
      var rule = rule
      rule.videoIDs = videos.compactMap { $0.0 == rule.id.uuidString ? $0.1 : nil }
      rule.pageIDs = pages.compactMap { $0.0 == rule.id.uuidString ? $0.1 : nil }
      return rule
    } + old.compactMap(\.self)
  }

  private static func rule(_ row: Database.Row) -> ReplyRule? {
    guard let link = row.text(3).flatMap(URL.init(string:)) else { return nil }
    return try? ReplyRule(
      id: StoredID.uuid(row.requiredText(0)), title: row.requiredText(1), keyword: row.requiredText(2), answers: .init(stored: row.integer(8)), link: link,
      followersOnly: row.integer(4) != 0, isOn: row.integer(5) != 0, since: StoredDate.date(row.requiredText(6)),
      mediaIDs: row.text(7).map { [$0] } ?? [])
  }

  /// Not an edit of the reel, so what was approved stays approved.
  public func setReplies(_ isOn: Bool, for id: UUID) throws {
    try database.transaction {
      for sql in ["UPDATE reels SET replies_on = ? WHERE id = ?", "UPDATE old_posts SET is_on = ? WHERE id = ?"] {
        try database.run(sql, [.integer(isOn ? 1 : 0), .text(id.uuidString)])
      }
    }
  }

  /// An older post, or a reel that is already out. Before a reel goes out its reply is part of what is approved, so it
  /// changes on the reel's own page.
  public func save(_ rule: ReplyRule) throws {
    let keyword = rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    try database.transaction {
      if try reels().contains(where: { $0.id == rule.id }) {
        let posts = try posts().filter { $0.reelID == rule.id }
        guard posts.contains(where: { $0.status == .published }) else { throw StoreError.notEditable }
        try database.run(
          "UPDATE reels SET reply_keyword = ?, reply_link = ?, followers_only = ?, replies_on = ?, answers_all = ? WHERE id = ?",
          [
            SQLValue(keyword.isEmpty ? nil : keyword), .text(rule.link.absoluteString), .integer(rule.followersOnly ? 1 : 0),
            .integer(rule.isOn ? 1 : 0), .integer(Int64(rule.answers.rawValue)), .text(rule.id.uuidString),
          ])
        return
      }
      guard let media = rule.mediaIDs.first ?? rule.videoIDs.first ?? rule.pageIDs.first else { throw StoreError.changed }
      try database.run(
        """
        INSERT INTO old_posts (id, media_id, title, keyword, link, followers_only, is_on, created_at, answers_all, platform)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET title = excluded.title, keyword = excluded.keyword, link = excluded.link,
          followers_only = excluded.followers_only, is_on = excluded.is_on, answers_all = excluded.answers_all
        """,
        [
          .text(rule.id.uuidString), .text(media), .text(rule.title), .text(keyword), .text(rule.link.absoluteString),
          .integer(rule.followersOnly ? 1 : 0), .integer(rule.isOn ? 1 : 0), .text(StoredDate.text(rule.since)),
          .integer(Int64(rule.answers.rawValue)), .text((rule.onlyPlatform ?? .instagram).rawValue),
        ])
    }
  }

  public func deleteOldPost(_ id: UUID) throws {
    try database.run("DELETE FROM old_posts WHERE id = ?", [.text(id.uuidString)])
  }

  // MARK: Log

  public func lastReplyNumber() throws -> Int {
    Int(try database.query("SELECT COALESCE(MAX(id), 0) FROM reply_log") { $0.integer(0) }.first ?? 0)
  }

  /// After three months only what happened and when stays, for the numbers. Who it was and what they wrote goes.
  public func forgetOldPeople(at now: Date) throws {
    try database.run(
      "UPDATE reply_log SET username = '', comment = '' WHERE at < ? AND username != ''",
      [.text(StoredDate.text(now.addingTimeInterval(-90 * 86400)))])
  }

  public func add(_ entries: [ReplyLogEntry]) throws {
    try database.transaction {
      for entry in entries {
        try database.run(
          "INSERT OR IGNORE INTO reply_log (id, rule_id, username, comment, result, at) VALUES (?, ?, ?, ?, ?, ?)",
          [
            .integer(Int64(entry.id)), .text(entry.ruleID.uuidString), .text(entry.username), .text(entry.comment),
            .text(entry.result.rawValue), .text(StoredDate.text(entry.at)),
          ])
      }
    }
  }

  /// Newest first.
  public func replyLog(limit: Int) throws -> [ReplyLogEntry] {
    try readLog("ORDER BY id DESC LIMIT ?", .integer(Int64(limit)))
  }

  public func replyLog(since: Date) throws -> [ReplyLogEntry] {
    try readLog("WHERE at >= ? ORDER BY id DESC", .text(StoredDate.text(since)))
  }

  private func readLog(_ which: String, _ value: SQLValue) throws -> [ReplyLogEntry] {
    try database.query("SELECT id, rule_id, username, comment, result, at FROM reply_log \(which)", [value]) { row -> ReplyLogEntry? in
      guard let result = row.text(4).flatMap(ReplyResult.init(rawValue:)) else { return nil }
      return try? ReplyLogEntry(
        id: Int(row.integer(0)), ruleID: StoredID.uuid(row.requiredText(1)), username: row.requiredText(2),
        comment: row.requiredText(3), result: result, at: StoredDate.date(row.requiredText(5)))
    }.compactMap(\.self)
  }

  /// Someone asked to be forgotten.
  public func forgetPerson(_ username: String) throws {
    try database.run("DELETE FROM reply_log WHERE username = ?", [.text(username)])
  }

  /// For a new service, which counts from one again.
  public func forgetReplyLog() throws { try database.execute("DELETE FROM reply_log") }

  // MARK: Settings

  public func setting<T: Decodable>(_ key: SettingKey, as type: T.Type) throws -> T? {
    let text = try database.query("SELECT value FROM settings WHERE key = ?", [.text(key.rawValue)]) { $0.text(0) }
    return try text.first?.map { try JSONDecoder().decode(type, from: Data($0.utf8)) }
  }

  /// nil removes it.
  public func set<T: Encodable>(_ value: T?, for key: SettingKey) throws {
    guard let value else { return try database.run("DELETE FROM settings WHERE key = ?", [.text(key.rawValue)]) }
    try database.run(
      "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)",
      [.text(key.rawValue), .text(String(decoding: try JSONEncoder().encode(value), as: UTF8.self))])
  }
}

#if DEBUG
  extension ReelStore {
    /// Tests only: the file as a damaged disk would leave it.
    public func breakForTests(_ sql: String) throws { try database.execute(sql) }
  }
#endif
