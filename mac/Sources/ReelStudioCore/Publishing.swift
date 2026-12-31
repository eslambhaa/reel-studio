import Foundation

/// A post as the customer's service has it.
public struct RemotePost: Decodable, Equatable, Sendable {
  public enum State: String, Decodable, Sendable {
    case waiting, preparing, ready, publishing, published, failed, unknown, missed, cancelled
  }
  public let id: UUID
  public let attempt: Int
  public let state: State
  public var externalId: String?
  public var url: String?
  public var error: String?
  public var publishedAt: String?

  public init(id: UUID, attempt: Int, state: State) { (self.id, self.attempt, self.state) = (id, attempt, state) }

  public static func taken(_ post: Post) -> RemotePost { RemotePost(id: post.id, attempt: post.attempt, state: .waiting) }
  /// Something that is only known by its number at the platform.
  public static func at(_ post: Post, _ state: State, id: String? = nil, url: String? = nil, error: String? = nil) -> RemotePost {
    var remote = RemotePost(id: post.id, attempt: post.attempt, state: state)
    (remote.externalId, remote.url, remote.error) = (id, url, error)
    return remote
  }
  public static func missed(_ post: Post) -> RemotePost { RemotePost(id: post.id, attempt: post.attempt, state: .missed) }
  /// Nobody can say any more whether it went out.
  public static func lost(_ post: Post) -> RemotePost { RemotePost(id: post.id, attempt: post.attempt, state: .unknown) }
}

/// What the service needs to publish one post.
public struct PostOrder: Encodable, Equatable, Sendable {
  public let reel: UUID
  public let platform: Platform
  public let attempt: Int
  public let due: String
  public let caption: String
  /// nil with `images`.
  public let video: String?
  public let cover: String?
  public let images: [String]?
  /// The service refuses it when another account is connected there.
  public let account: String?
  public var firstComment: String?

  private enum Key: String, CodingKey { case reel, platform, attempt, due, caption, video, cover, images, account, firstComment }

  public func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: Key.self)
    try values.encode(reel, forKey: .reel)
    try values.encode(platform, forKey: .platform)
    try values.encode(attempt, forKey: .attempt)
    try values.encode(due, forKey: .due)
    try values.encode(caption, forKey: .caption)
    try values.encode(video, forKey: .video)
    try values.encode(cover, forKey: .cover)  // null, not missing: the service wants to be told
    try values.encode(images, forKey: .images)
    try values.encode(account, forKey: .account)
    try values.encodeIfPresent(firstComment, forKey: .firstComment)
  }
}

/// A reel's files on their way to the service. Kept, so closing the app halfway loses nothing.
public struct Upload: Codable, Equatable, Sendable {
  public static let piece = 2 * 1024 * 1024
  /// The free service has 1 GB, a thousand pieces a day, and clears up 200 pieces of a file at most.
  public static let largest = 400_000_000

  /// The names of the files at the service. Long and random: whoever has one can watch the video.
  public let video: String
  public let cover: String?
  /// The same for pictures, when it is a carousel.
  public let images, imagePaths: [String]
  /// What they were made from.
  public let videoPath: String
  public let coverPath: String?
  /// The service throws them away after this.
  public let until: Date
  /// The video's size. 0: not looked at yet.
  public var size = 0
  /// Pieces that arrived.
  public var done = 0
  public var isWhole = false
  /// How often the service said that it does not have them.
  public var misses = 0

  public init(of reel: Reel, until: Date) {
    func name() -> String {
      var random = SystemRandomNumberGenerator()
      return (0..<2).map { _ in String(format: "%016llx", random.next() as UInt64) }.joined()
    }
    (video, cover) = (name(), reel.coverPath.map { _ in name() })
    (images, imagePaths) = (reel.slides.map { _ in name() }, reel.slides)
    (videoPath, coverPath, self.until) = (reel.videoPath, reel.coverPath, until.wholeMilliseconds)
  }

  /// One from an older version has no pictures, and goes on from where it was.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    (video, videoPath) = (try values.decode(String.self, forKey: .video), try values.decode(String.self, forKey: .videoPath))
    cover = try values.decodeIfPresent(String.self, forKey: .cover)
    coverPath = try values.decodeIfPresent(String.self, forKey: .coverPath)
    images = try values.decodeIfPresent([String].self, forKey: .images) ?? []
    imagePaths = try values.decodeIfPresent([String].self, forKey: .imagePaths) ?? []
    until = try values.decode(Date.self, forKey: .until)
    (size, done) = (try values.decode(Int.self, forKey: .size), try values.decode(Int.self, forKey: .done))
    (isWhole, misses) = (try values.decode(Bool.self, forKey: .isWhole), try values.decode(Int.self, forKey: .misses))
  }

  /// Can it still be used for this reel, for a post at this time?
  public func fits(_ reel: Reel, due: Date) -> Bool {
    videoPath == reel.videoPath && coverPath == reel.coverPath && imagePaths == reel.slides && until > due.addingTimeInterval(Post.latestStart)
  }

  public var pieces: Int { (size + Self.piece - 1) / Self.piece }
  public var progress: Double { size == 0 ? 0 : Double(done) / Double(pieces) }
}

extension Platform {
  /// Instagram and Facebook go out from the customer's service.
  public var isPublishedByService: Bool { self == .instagram || self == .facebook }
  /// Goes out by itself at its time. TikTok does not.
  public var isAutomatic: Bool { self != .tiktok }
}

extension Post {
  public func order(for reel: Reel, _ upload: Upload) -> PostOrder? {
    guard let scheduledAt, status == .scheduled else { return nil }
    return PostOrder(
      reel: reelID, platform: platform, attempt: attempt, due: StoredDate.text(scheduledAt), caption: reel.caption(for: platform),
      video: upload.images.isEmpty ? upload.video : nil, cover: upload.cover, images: upload.images.isEmpty ? nil : upload.images,
      account: account, firstComment: platform == .instagram ? reel.firstComment : nil)
  }

  /// Takes what the service says, by the allowed moves only. false: it is about an older approval, or nothing is new.
  mutating func absorb(_ remote: RemotePost, at now: Date) -> Bool {
    guard delivery.sentAt != nil, remote.attempt == attempt, !isRemoved else { return false }
    if status == .scheduled && remote.state == .cancelled {
      // It was taken back, and the answer to that was lost: here it is still approved. It needs a new order.
      renewApproval(at: now)
      return true
    }
    // It started in time, even when this Mac hears about it days later.
    let then = min(now, scheduledAt ?? now)
    var post = self
    func move(_ events: PostEvent...) -> Bool {
      do { for event in events { try post.apply(event, at: then) } } catch { return false }
      return true
    }
    let moved: Bool =
      switch (status, remote.state) {
      case (.scheduled, .waiting), (.scheduled, .preparing), (.scheduled, .ready): delivery.deliveredAt == nil
      case (.scheduled, .publishing): move(.start)
      case (.scheduled, .published): move(.start, .succeed)
      case (.publishing, .published): move(.succeed)
      case (.unknown, .published): move(.confirmPublished)
      case (.scheduled, .failed): move(.start, .failBeforeSend)
      case (.publishing, .failed): move(.failBeforeSend)
      case (.unknown, .failed): move(.confirmNotPublished)
      case (.scheduled, .unknown): move(.start, .loseTrack)
      case (.publishing, .unknown): move(.loseTrack)
      case (.scheduled, .missed): move(.expire)
      // The address can come a moment after the rest.
      case (.published, .published): (delivery.url == nil && remote.url != nil) || (remote.error != nil && delivery.failure != remote.error)
      default: false
      }
    guard moved else { return false }
    if post.delivery.deliveredAt == nil { post.delivery.deliveredAt = now.wholeMilliseconds }
    post.delivery.externalID = remote.externalId
    post.delivery.url = remote.url.flatMap(URL.init(string:))
    post.delivery.failure = remote.error
    post.delivery.publishedAt = remote.publishedAt.flatMap { try? StoredDate.date($0) }
    self = post
    return true
  }
}

extension ReelStore {
  /// Before the order leaves this Mac: from here on the service may have it, whatever answer comes back.
  public func markSent(_ sent: Post, at now: Date) throws {
    try change(sent.id) { post in
      guard post.status == .scheduled, post.attempt == sent.attempt else { throw StoreError.changed }
      if post.delivery.sentAt == nil { post.delivery.sentAt = now.wholeMilliseconds }
    }
  }

  /// `store`: which database the answer came from. With another one than before, a post whose time has come and that is
  /// not listed may have gone out all the same. That is written down together with the new name, or not at all: the next
  /// look would take the new database for the old one, and order the post again.
  @discardableResult
  public func absorb(_ remote: [RemotePost], from store: String? = nil, at now: Date) throws -> Bool {
    let byID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    return try database.transaction {
      var isNew = false
      if let store {
        let known = try setting(.serviceStore, as: String.self)
        if let known, known != store { isNew = try lose(at: now) { byID[$0.id] == nil } }
        if known != store { try set(store, for: .serviceStore) }
      }
      for var post in try posts() {
        guard let remote = byID[post.id], post.absorb(remote, at: now) else { continue }
        try write(post)
        isNew = true
      }
      return isNew
    }
  }

  /// Posts that were handed over, whose time has come, and that nobody can say anything about any more.
  private func lose(at now: Date, where isLost: (Post) -> Bool) throws -> Bool {
    var isNew = false
    for var post in try posts()
    where post.isHandedOver && post.platform.isPublishedByService && post.scheduledAt.map({ $0 <= now }) ?? true && isLost(post) {
      guard post.absorb(.lost(post), at: now) else { continue }
      try write(post)
      isNew = true
    }
    return isNew
  }

  /// The service these went to is gone. What was still to come can be ordered again. What was due may be out.
  public func loseService(at now: Date) throws {
    try database.transaction {
      _ = try lose(at: now) { _ in true }
      for var post in try posts() where post.isHandedOver && post.platform.isPublishedByService {
        post.renewApproval(at: now)
        try write(post)
      }
    }
  }

  /// The service let go of them, so they are ours to change again.
  public func markRecalled(_ ids: [UUID]) throws {
    try database.transaction {
      for id in ids {
        guard var post = try storedPost(id), post.isHandedOver else { continue }
        post.delivery = Delivery()
        try write(post)
      }
    }
  }

  public func approveAgain(_ ids: [UUID], at now: Date) throws {
    for id in ids { try change(id) { $0.renewApproval(at: now) } }
  }

  /// Approves for right now. The few seconds keep it from being late before it is saved.
  public func approveNow(_ seen: ReelEntry, at now: Date) throws -> ReelEntry {
    guard try entry(seen.id) == seen else { throw StoreError.changed }
    var draft = seen.draft
    draft.scheduledAt = now.addingTimeInterval(5)
    return try approve(try save(draft, at: now), at: now)
  }

  /// One platform that failed or missed its time, with the reel exactly as it was approved.
  public func retry(_ id: UUID, at now: Date) throws {
    try change(id) { post in
      guard [.failed, .missed].contains(post.status) else { throw StoreError.changed }
      try post.reschedule(to: now.addingTimeInterval(5), at: now)
      try approve(&post, at: now)
    }
  }

  /// The reel no longer goes to this platform. Only for one that is not out, and not at the service.
  public func dropPost(_ id: UUID) throws {
    try database.transaction {
      guard let post = try storedPost(id), !post.isLockedForGood else { throw StoreError.notEditable }
      guard !post.isHandedOver else { throw StoreError.handedOver }
      try database.run("DELETE FROM posts WHERE id = ?", [.text(id.uuidString)])
    }
  }

  /// It is no longer on the platform.
  public func markRemoved(_ id: UUID) throws {
    try database.transaction {
      guard var post = try storedPost(id), post.status == .published else { throw StoreError.changed }
      // Or home would show it as a reel from outside the app. What the account had each day stays.
      if let media = post.delivery.externalID {
        try database.run("DELETE FROM media_numbers WHERE media = ?", [.text(media)])
        try database.run("DELETE FROM account_media WHERE id = ?", [.text(media)])
      }
      try database.run("DELETE FROM youtube_uploads WHERE post_id = ?", [.text(id.uuidString)])
      (post.delivery.failure, post.delivery.externalID, post.delivery.url) = (Post.removed, nil, nil)
      try write(post)
    }
  }

  /// Takes a reel that is out off the list. What is on the platforms stays there.
  public func forget(_ id: UUID) throws {
    try database.transaction {
      let posts = try posts().filter { $0.reelID == id }
      guard !posts.isEmpty, !posts.contains(where: { [.publishing, .unknown].contains($0.status) }) else { throw StoreError.notEditable }
      guard !posts.contains(where: { $0.status == .scheduled && $0.platform.isAutomatic }) else { throw StoreError.handedOver }
      try database.run("DELETE FROM reels WHERE id = ?", [.text(id.uuidString)])
    }
  }

  /// Files that went to a service that is no longer used.
  public func forgetUploads() throws { try database.execute("DELETE FROM uploads") }

  public func postedByHand(_ id: UUID, at now: Date) throws {
    try change(id) { post in
      guard post.platform == .tiktok else { throw StoreError.changed }
      try post.apply(.postByHand, at: now)
      post.delivery.publishedAt = now.wholeMilliseconds
    }
  }

  private func change(_ id: UUID, _ body: (inout Post) throws -> Void) throws {
    try database.transaction {
      guard var post = try storedPost(id) else { throw StoreError.changed }
      try body(&post)
      try write(post)
    }
  }

  // MARK: Files on their way

  public func upload(of reel: UUID) throws -> Upload? {
    try database.query("SELECT value FROM uploads WHERE reel_id = ?", [.text(reel.uuidString)]) { $0.text(0) }.first?
      .flatMap { try? JSONDecoder().decode(Upload.self, from: Data($0.utf8)) }
  }

  public func save(_ upload: Upload?, of reel: UUID) throws {
    guard let upload else {
      return try database.run("DELETE FROM uploads WHERE reel_id = ?", [.text(reel.uuidString)])
    }
    try database.run(
      "INSERT OR REPLACE INTO uploads (reel_id, value) VALUES (?, ?)",
      [.text(reel.uuidString), .text(String(decoding: try JSONEncoder().encode(upload), as: UTF8.self))])
  }
}
