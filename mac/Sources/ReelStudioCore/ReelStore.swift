import Foundation

/// Everything the app keeps on this Mac, except keys (see `SecretStore`).
public actor ReelStore {
  private let database: Database

  public init(directory: URL) throws {
    let files = FileManager.default
    let file = directory.appending(path: "reelstudio.sqlite")
    do {
      try files.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    } catch { throw DatabaseError.failed(error.localizedDescription) }
    if !files.fileExists(atPath: file.path) {
      guard files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
        throw DatabaseError.failed("Cannot create \(file.lastPathComponent)")
      }
    }
    database = try Database(file: file)
    try Self.upgrade(database)
  }

  private static func upgrade(_ database: Database) throws {
    func version() throws -> Int { Int(try database.query("PRAGMA user_version") { $0.integer(0) }.first ?? 0) }
    guard try version() <= Schema.migrations.count else { throw DatabaseError.newerVersion(try version()) }
    try database.execute("PRAGMA journal_mode = WAL")
    try database.transaction {
      // Read again inside the transaction: another window may have upgraded the file.
      for (index, sql) in Schema.migrations.enumerated().dropFirst(try version()) {
        try database.execute(sql)
        try database.execute("PRAGMA user_version = \(index + 1)")
      }
    }
  }

  public func save(_ reel: Reel) throws {
    // An update, not a replace: replacing the row would delete the reel's posts.
    try database.run(
      """
      INSERT INTO reels (id, title, video_path, cover_path, caption, reply_keyword, reply_link, followers_only, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET title = excluded.title, video_path = excluded.video_path,
        cover_path = excluded.cover_path, caption = excluded.caption, reply_keyword = excluded.reply_keyword,
        reply_link = excluded.reply_link, followers_only = excluded.followers_only
      """,
      [
        .text(reel.id.uuidString), .text(reel.title), .text(reel.videoPath), SQLValue(reel.coverPath),
        .text(reel.caption), SQLValue(reel.replyKeyword), SQLValue(reel.replyLink?.absoluteString),
        .integer(reel.followersOnly ? 1 : 0), .text(StoredDate.text(reel.createdAt)),
      ])
  }

  /// Newest first.
  public func reels() throws -> [Reel] {
    try database.query(
      """
      SELECT id, title, video_path, cover_path, caption, reply_keyword, reply_link, followers_only, created_at
      FROM reels ORDER BY created_at DESC, id
      """
    ) { row in
      Reel(
        id: try StoredID.uuid(row.requiredText(0)), title: try row.requiredText(1), videoPath: try row.requiredText(2),
        coverPath: row.text(3), caption: try row.requiredText(4), replyKeyword: row.text(5),
        replyLink: row.text(6).flatMap(URL.init(string:)), followersOnly: row.integer(7) != 0,
        createdAt: try StoredDate.date(row.requiredText(8)))
    }
  }

  /// Also deletes the reel's posts.
  public func delete(_ id: UUID) throws {
    try database.run("DELETE FROM reels WHERE id = ?", [.text(id.uuidString)])
  }

  public func save(_ post: Post) throws {
    try database.run(
      """
      INSERT INTO posts (id, reel_id, platform, status, scheduled_at, approved_at) VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET status = excluded.status, scheduled_at = excluded.scheduled_at,
        approved_at = excluded.approved_at
      """,
      [
        .text(post.id.uuidString), .text(post.reelID.uuidString), .text(post.platform.rawValue),
        .text(post.status.rawValue), SQLValue(post.scheduledAt.map(StoredDate.text)),
        SQLValue(post.approvedAt.map(StoredDate.text)),
      ])
  }

  public func posts() throws -> [Post] {
    try database.query("SELECT id, reel_id, platform, status, scheduled_at, approved_at FROM posts ORDER BY id") {
      row in
      guard let platform = Platform(rawValue: try row.requiredText(2)),
        let status = PostStatus(rawValue: try row.requiredText(3))
      else { throw DatabaseError.failed("Unknown platform or status") }
      return Post(
        id: try StoredID.uuid(row.requiredText(0)), reelID: try StoredID.uuid(row.requiredText(1)), platform: platform,
        status: status, scheduledAt: try row.text(4).map(StoredDate.date),
        approvedAt: try row.text(5).map(StoredDate.date))
    }
  }

  /// Marks scheduled posts whose time passed too long ago, so nothing goes out hours late. Returns them.
  public func expireLatePosts(at now: Date) throws -> [Post] {
    var missed: [Post] = []
    try database.transaction {
      for var post in try posts() where post.isTooLate(at: now) {
        try post.apply(.expire, at: now)
        try save(post)
        missed.append(post)
      }
    }
    return missed
  }
}

enum StoredID {
  static func uuid(_ text: String) throws -> UUID {
    guard let id = UUID(uuidString: text) else { throw DatabaseError.failed("Bad id") }
    return id
  }
}

/// Dates are UTC text with milliseconds, so they sort correctly and Windows reads them the same way.
enum StoredDate {
  private static let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

  static func text(_ date: Date) -> String {
    // The formatter cuts instead of rounding; half a millisecond keeps .123 from becoming .122.
    date.wholeMilliseconds.addingTimeInterval(0.0005).formatted(style)
  }

  static func date(_ text: String) throws -> Date {
    guard let date = try? style.parse(text) else { throw DatabaseError.failed("Bad date") }
    return date.wholeMilliseconds
  }
}
