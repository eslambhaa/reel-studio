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
    func size(_ path: String) -> Int { (try? files.attributesOfItem(atPath: path)[.size] as? Int) ?? 0 }
    // SQLite would start an empty file here and throw the leftovers away.
    if size(file.path) == 0, ["-wal", "-journal"].contains(where: { size(file.path + $0) > 0 }) {
      throw DatabaseError.damaged
    }
    // O_EXCL: never replaces a file another copy of the app has just made.
    let descriptor = Darwin.open(file.path, O_CREAT | O_EXCL | O_RDWR, 0o600)
    if descriptor >= 0 {
      close(descriptor)
    } else if errno != EEXIST {
      throw DatabaseError.failed("Cannot create \(file.lastPathComponent)")
    }
    database = try Database(file: file)
    try Self.upgrade(database)
  }

  private static func upgrade(_ database: Database) throws {
    func version() throws -> Int { Int(try database.query("PRAGMA user_version") { $0.integer(0) }.first ?? 0) }
    guard try version() <= Schema.migrations.count else { throw DatabaseError.newerVersion(try version()) }
    guard try version() >= 0 else { throw DatabaseError.damaged }
    // Not WAL: that leaves recent work in a second file, which is lost when only the main one is kept.
    try database.execute("PRAGMA journal_mode = DELETE")
    try database.transaction {
      // Read again inside the transaction: another window may have upgraded the file.
      for (index, sql) in Schema.migrations.enumerated().dropFirst(try version()) {
        try database.execute(sql)
        try database.execute("PRAGMA user_version = \(index + 1)")
      }
    }
  }

  /// Changing a reel cancels the approval of its scheduled posts: only what was approved may go out.
  public func save(_ reel: Reel) throws {
    try database.transaction {
      let changed = try reels().first { $0.id == reel.id } != reel
      try write(reel)
      guard changed else { return }
      for var post in try posts() where post.reelID == reel.id && post.status == .scheduled {
        try post.apply(.edit, at: .now)
        try write(post)
      }
    }
  }

  private func write(_ reel: Reel) throws {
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

  /// What can be read, after marking late posts as missed. `unreadable` counts rows that were skipped; they stay in
  /// the file untouched. One transaction: if anything is damaged, nothing in the file changes.
  public func library(at now: Date) throws -> (reels: [Reel], posts: [Post], unreadable: Int) {
    let (reels, posts) = try database.transaction {
      let reels = try storedReels()
      try expireLatePosts(at: now)
      return (reels, try storedPosts())
    }
    let (goodReels, goodPosts) = (reels.compactMap(\.self), posts.compactMap(\.self))
    return (goodReels, goodPosts, reels.count + posts.count - goodReels.count - goodPosts.count)
  }

  /// Newest first.
  public func reels() throws -> [Reel] { try storedReels().compactMap(\.self) }
  public func posts() throws -> [Post] { try storedPosts().compactMap(\.self) }

  private func storedReels() throws -> [Reel?] {
    try database.query(
      """
      SELECT id, title, video_path, cover_path, caption, reply_keyword, reply_link, followers_only, created_at
      FROM reels ORDER BY created_at DESC, id
      """
    ) { row in
      try? Reel(
        id: StoredID.uuid(row.requiredText(0)), title: row.requiredText(1), videoPath: row.requiredText(2),
        coverPath: row.text(3), caption: row.requiredText(4), replyKeyword: row.text(5),
        replyLink: row.text(6).flatMap(URL.init(string:)), followersOnly: row.integer(7) != 0,
        createdAt: StoredDate.date(row.requiredText(8)))
    }
  }

  /// Also deletes the reel's posts.
  public func delete(_ id: UUID) throws {
    try database.run("DELETE FROM reels WHERE id = ?", [.text(id.uuidString)])
  }

  /// New posts start as drafts. There is no way to save a changed copy: it could bring back a cancelled approval.
  public func add(_ post: Post) throws {
    guard post.status == .draft else { throw DatabaseError.failed("A new post must be a draft") }
    try database.transaction {
      guard try storedPost(post.id) == nil else { throw DatabaseError.failed("The post is already saved") }
      try write(post)
    }
  }

  /// Applies the event to the post as it is stored now, not to the copy the caller read earlier.
  @discardableResult
  public func apply(_ event: PostEvent, to id: UUID, at now: Date) throws -> Post {
    try database.transaction {
      guard var post = try storedPost(id) else { throw DatabaseError.failed("No such post") }
      try post.apply(event, at: now)
      try write(post)
      return post
    }
  }

  private func storedPost(_ id: UUID) throws -> Post? { try posts().first { $0.id == id } }

  private func write(_ post: Post) throws {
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

  private func storedPosts() throws -> [Post?] {
    try database.query("SELECT id, reel_id, platform, status, scheduled_at, approved_at FROM posts ORDER BY id") {
      row in
      guard let platform = row.text(2).flatMap(Platform.init(rawValue:)),
        let status = row.text(3).flatMap(PostStatus.init(rawValue:))
      else { return nil }
      return try? Post(
        id: StoredID.uuid(row.requiredText(0)), reelID: StoredID.uuid(row.requiredText(1)), platform: platform,
        status: status, scheduledAt: row.text(4).map(StoredDate.date), approvedAt: row.text(5).map(StoredDate.date))
    }
  }

  /// Marks scheduled posts whose time passed too long ago, so nothing goes out hours late.
  private func expireLatePosts(at now: Date) throws {
    for var post in try posts() where post.isTooLate(at: now) {
      try post.apply(.expire, at: now)
      try write(post)
    }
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
