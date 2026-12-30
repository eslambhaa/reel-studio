import Foundation

/// Everything the app keeps on this Mac, except keys (see `SecretStore`).
public actor ReelStore {
  let database: Database
  /// Every reel there was when the file was opened.
  let idsAtOpen: Set<UUID>

  public init(directory: URL) throws {
    let files = FileManager.default
    let file = directory.appending(path: "reelstudio.sqlite")
    do {
      try files.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      // The attributes above are only for a new folder.
      try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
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
    idsAtOpen = Set(
      try database.query("SELECT id FROM reels") { $0.text(0).flatMap(UUID.init(uuidString:)) }.compactMap(\.self))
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

  /// Saves the reel and makes its posts match the chosen platforms and time. Any change cancels the approval:
  /// only what was approved may go out.
  public func save(_ draft: ReelDraft, at now: Date) throws -> ReelEntry {
    try database.transaction {
      let old = try entry(draft.reel.id)
      let posts = old?.posts ?? []
      guard !posts.contains(where: \.isLockedForGood) else { throw StoreError.notEditable }
      guard !posts.contains(where: \.isHandedOver) else { throw StoreError.handedOver }
      let changed = old?.reel != draft.reel || Set(posts.map(\.platform)) != draft.platforms
      try write(draft.reel)
      let due = draft.scheduledAt?.wholeMilliseconds
      for var post in posts {
        guard draft.platforms.contains(post.platform) else {
          try database.run("DELETE FROM posts WHERE id = ?", [.text(post.id.uuidString)])
          continue
        }
        if changed && post.status == .scheduled { try post.apply(.edit, at: now) }
        if let due, due != post.scheduledAt { try post.reschedule(to: due, at: now) }
        try write(post)
      }
      for platform in Platform.allCases where draft.platforms.contains(platform) {
        guard !posts.contains(where: { $0.platform == platform }) else { continue }
        try write(Post(reelID: draft.reel.id, platform: platform, scheduledAt: due ?? old?.draft.scheduledAt))
      }
      return try saved(draft.reel.id)
    }
  }

  /// All platforms or none, and only if the stored reel is still the one that was on screen.
  /// Changes nothing but the title, and only of what was on screen.
  public func rename(_ seen: ReelEntry, to title: String) throws -> ReelEntry {
    try database.transaction {
      guard try entry(seen.id) == seen else { throw StoreError.changed }
      guard !seen.posts.contains(where: { $0.isLockedForGood || $0.status == .scheduled }) else { throw StoreError.notEditable }
      var reel = seen.reel
      reel.title = title
      try write(reel)
      return try saved(seen.id)
    }
  }

  public func approve(_ seen: ReelEntry, at now: Date) throws -> ReelEntry {
    try database.transaction {
      guard try entry(seen.id) == seen else { throw StoreError.changed }
      guard !seen.posts.isEmpty else { throw StoreError.noPlatform }
      for var post in seen.posts where post.status != .scheduled {
        if post.status == .draft { try post.apply(.submit, at: now) }
        if post.status == .awaitingApproval, let due = post.scheduledAt, due <= now { throw StoreError.timePassed }
        try approve(&post, at: now)
        try write(post)
      }
      return try saved(seen.id)
    }
  }

  /// For the account that is connected now, and no other.
  func approve(_ post: inout Post, at now: Date) throws {
    try post.apply(.approve, at: now)
    post.account = try setting(.accounts, as: [String: String].self)?[post.platform.rawValue]
  }

  /// What is connected now. What was approved before anything was connected is for the first account that is.
  public func know(_ accounts: [Platform: String]) throws {
    try database.transaction {
      let before = try setting(.accounts, as: [String: String].self) ?? [:]
      let known = before.merging(accounts.map { ($0.key.rawValue, $0.value) }) { $1 }
      if known != before { try set(known, for: .accounts) }
      for var post in try posts() where post.status == .scheduled && post.account == nil {
        guard let account = known[post.platform.rawValue] else { continue }
        post.account = account
        try write(post)
      }
    }
  }

  /// Opens an approved reel for changes.
  public func cancelApproval(_ id: UUID, at now: Date) throws -> ReelEntry {
    try database.transaction {
      let posts = try entry(id)?.posts ?? []
      guard !posts.contains(where: \.isLockedForGood) else { throw StoreError.notEditable }
      guard !posts.contains(where: \.isHandedOver) else { throw StoreError.handedOver }
      for var post in posts where post.status == .scheduled {
        try post.apply(.edit, at: now)
        try write(post)
      }
      return try saved(id)
    }
  }

  func entry(_ id: UUID) throws -> ReelEntry? {
    ReelEntry.group(try reels().filter { $0.id == id }, try posts()).first
  }

  func saved(_ id: UUID) throws -> ReelEntry {
    guard let entry = try entry(id) else { throw StoreError.changed }
    return entry
  }

  /// Changing a reel cancels the approval of its scheduled posts.
  func save(_ reel: Reel) throws {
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
      INSERT INTO reels (id, title, video_path, cover_path, caption, reply_keyword, reply_link, followers_only, created_at, captions, slides, answers_all, first_comment)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET title = excluded.title, video_path = excluded.video_path,
        cover_path = excluded.cover_path, caption = excluded.caption, reply_keyword = excluded.reply_keyword,
        reply_link = excluded.reply_link, followers_only = excluded.followers_only, captions = excluded.captions, slides = excluded.slides,
        answers_all = excluded.answers_all, first_comment = excluded.first_comment
      """,
      [
        .text(reel.id.uuidString), .text(reel.title), .text(reel.videoPath), SQLValue(reel.coverPath),
        .text(reel.caption), SQLValue(reel.replyKeyword), SQLValue(reel.replyLink?.absoluteString),
        .integer(reel.followersOnly ? 1 : 0), .text(StoredDate.text(reel.createdAt)),
        SQLValue(reel.captions.isEmpty ? nil : try Self.json(reel.captions)),
        SQLValue(reel.slides.isEmpty ? nil : String(decoding: try JSONEncoder().encode(reel.slides), as: UTF8.self)),
        .integer(Int64(reel.answers.rawValue)), SQLValue(reel.firstComment),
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

  private static func json(_ captions: [Platform: String]) throws -> String {
    let byName = Dictionary(uniqueKeysWithValues: captions.map { ($0.key.rawValue, $0.value) })
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return String(decoding: try encoder.encode(byName), as: UTF8.self)
  }

  private static func captions(_ json: String?) -> [Platform: String] {
    let byName = json.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) } ?? [:]
    return Dictionary(byName.compactMap { name, text in Platform(rawValue: name).map { ($0, text) } }, uniquingKeysWith: { $1 })
  }

  /// Newest first.
  public func reels() throws -> [Reel] { try storedReels().compactMap(\.self) }
  public func posts() throws -> [Post] { try storedPosts().compactMap(\.self) }

  private func storedReels() throws -> [Reel?] {
    try database.query(
      """
      SELECT id, title, video_path, cover_path, caption, reply_keyword, reply_link, followers_only, created_at, captions, slides, answers_all, first_comment
      FROM reels ORDER BY created_at DESC, id
      """
    ) { row in
      guard var reel = try? Reel(
        id: StoredID.uuid(row.requiredText(0)), title: row.requiredText(1), videoPath: row.requiredText(2),
        coverPath: row.text(3), caption: row.requiredText(4), replyKeyword: row.text(5),
        replyLink: row.text(6).flatMap(URL.init(string:)), followersOnly: row.integer(7) != 0,
        createdAt: StoredDate.date(row.requiredText(8)))
      else { return nil }
      reel.captions = Self.captions(row.text(9))
      (reel.answers, reel.firstComment) = (.init(stored: row.integer(11)), row.text(12))
      if let slides = row.text(10) {
        // Without its pictures it would look like a video that is missing.
        guard let paths = try? JSONDecoder().decode([String].self, from: Data(slides.utf8)) else { return nil }
        reel.slides = paths
      }
      return reel
    }
  }

  /// Also deletes the reel's posts.
  public func delete(_ id: UUID) throws {
    try database.transaction {
      let posts = try posts().filter { $0.reelID == id }
      guard !posts.contains(where: \.isLockedForGood) else { throw StoreError.notEditable }
      guard !posts.contains(where: \.isHandedOver) else { throw StoreError.handedOver }
      try database.run("DELETE FROM reels WHERE id = ?", [.text(id.uuidString)])
    }
  }

  /// New posts start as drafts. There is no way to save a changed copy: it could bring back a cancelled approval.
  func add(_ post: Post) throws {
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

  func storedPost(_ id: UUID) throws -> Post? { try posts().first { $0.id == id } }

  func write(_ post: Post) throws {
    try database.run(
      """
      INSERT INTO posts (id, reel_id, platform, status, scheduled_at, approved_at, sent_at, delivered_at, published_at,
        external_id, external_url, last_error, attempt, account) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET status = excluded.status, scheduled_at = excluded.scheduled_at,
        approved_at = excluded.approved_at, sent_at = excluded.sent_at, delivered_at = excluded.delivered_at,
        published_at = excluded.published_at, external_id = excluded.external_id, external_url = excluded.external_url,
        last_error = excluded.last_error, attempt = excluded.attempt, account = excluded.account
      """,
      [
        .text(post.id.uuidString), .text(post.reelID.uuidString), .text(post.platform.rawValue),
        .text(post.status.rawValue), SQLValue(post.scheduledAt.map(StoredDate.text)),
        SQLValue(post.approvedAt.map(StoredDate.text)), SQLValue(post.delivery.sentAt.map(StoredDate.text)),
        SQLValue(post.delivery.deliveredAt.map(StoredDate.text)),
        SQLValue(post.delivery.publishedAt.map(StoredDate.text)), SQLValue(post.delivery.externalID),
        SQLValue(post.delivery.url?.absoluteString), SQLValue(post.delivery.failure),
        .integer(Int64(post.attempt)), SQLValue(post.account),
      ])
  }

  private func storedPosts() throws -> [Post?] {
    try database.query(
      """
      SELECT id, reel_id, platform, status, scheduled_at, approved_at, sent_at, delivered_at, published_at, external_id,
        external_url, last_error, attempt, account
      FROM posts ORDER BY id
      """
    ) { row in
      guard let platform = row.text(2).flatMap(Platform.init(rawValue:)),
        let status = row.text(3).flatMap(PostStatus.init(rawValue:))
      else { return nil }
      func date(_ column: Int32) throws -> Date? { try row.text(column).map(StoredDate.date) }
      guard
        var post = try? Post(
          id: StoredID.uuid(row.requiredText(0)), reelID: StoredID.uuid(row.requiredText(1)), platform: platform,
          status: status, scheduledAt: date(4), approvedAt: date(5)),
        let (sent, delivered, published) = try? (date(6), date(7), date(8))
      else { return nil }
      post.delivery = Delivery(
        sentAt: sent, deliveredAt: delivered, publishedAt: published, externalID: row.text(9),
        url: row.text(10).flatMap(URL.init(string:)), failure: row.text(11))
      post.attempt = Int(row.integer(12))
      post.account = row.text(13)
      return post
    }
  }

  /// Marks scheduled posts whose time passed too long ago, so nothing goes out hours late.
  private func expireLatePosts(at now: Date) throws {
    // One that was sent may be out by now. Only the service knows, and calling it missed would invite a second one.
    for var post in try posts() where post.isTooLate(at: now) && !post.isHandedOver {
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
