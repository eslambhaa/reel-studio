import Foundation
import Observation
import ReelStudioCore

/// Hands approved reels to the customer's service, and hears from it what came of them. The service publishes; this
/// Mac never does.
@MainActor @Observable
final class Publisher {
  enum Step: Equatable {
    case converting(Double)
    case uploading(Double)
    case toYouTube(Double)
  }
  /// Why a reel is not handed over yet.
  enum Problem: Hashable, CaseIterable {
    static let allCases: [Problem] =
      [.noService, .offline, .service, .full, .youTubeUsedUp, .youTubeRefused, .youTubeExpired, .noSpace, .video, .tooEarly] + Platform.allCases.filter(\.isAutomatic).map { .notConnected($0) }
    case noService, offline
    /// The service answers with an error.
    case service
    /// No free space left at the service.
    case full
    case youTubeUsedUp, youTubeRefused, youTubeExpired
    case noSpace, video
    /// The service keeps files for about a month.
    case tooEarly
    case notConnected(Platform)
  }

  /// By reel.
  private(set) var steps: [UUID: Step] = [:]
  private(set) var problems: [UUID: Problem] = [:]
  /// The same for YouTube, which goes its own way.
  private(set) var youTubeProblems: [UUID: Problem] = [:]
  /// The channel reels go to. nil: not connected, and then YouTube is not offered.
  private(set) var channel: String?
  /// Where the service can publish now.
  private(set) var connected: Set<Platform> = []
  /// The Facebook page, once the service has been asked. nil: not asked yet.
  private(set) var facebook: Page?
  enum Page: Equatable { case none, on, expired }

  typealias Convert = @Sendable (URL, URL, @escaping @Sendable (Double) -> Void) async throws -> Void

  static let earliest: TimeInterval = 30 * 86400
  @ObservationIgnored private let replies: Replies
  @ObservationIgnored private let secrets: SecretStore
  @ObservationIgnored private let http: HTTP
  @ObservationIgnored private let convert: Convert
  @ObservationIgnored private var work: Task<Void, Never>?
  /// The reel being handed over now.
  @ObservationIgnored private var current: UUID?
  /// Being taken back: nothing of these is sent.
  @ObservationIgnored private var recalling: Set<UUID> = []

  init(
    replies: Replies, secrets: SecretStore = SecretStore(), http: @escaping HTTP = Web.http,
    convert: @escaping Convert = { try await VideoConverter.convert($0, to: $1, progress: $2) }
  ) {
    (self.replies, self.secrets, self.http, self.convert) = (replies, secrets, http, convert)
    channel = (try? youTubeKeys())?.channel
  }

  // MARK: Every minute

  /// Hears the results, then hands over what is waiting. One at a time: a long upload is not started twice.
  func step(in library: Library, now: Date = .now) async {
    if let work { return await work.value }
    let task = Task {
      await run(library, now: now)
      if !Task.isCancelled { await runYouTube(library, now: now) }
    }
    work = task
    await task.value
    work = nil
  }

  private func run(_ library: Library, now: Date) async {
    let store = library.store
    guard let read = try? await store.library(at: now) else { return }
    let waiting = ReelEntry.group(read.reels, read.posts)
      .filter { $0.posts.contains { $0.status == .scheduled && $0.platform.isPublishedByService } }
      .sorted { ($0.draft.scheduledAt ?? .distantFuture) < ($1.draft.scheduledAt ?? .distantFuture) }
    problems = problems.filter { id, _ in waiting.contains { $0.id == id } }
    do {
      guard let service = try await replies.service(store) else {
        return mark(waiting, .noService)
      }
      let (name, orders) = try await service.orders()
      try await store.absorb(orders, from: name, at: now)
      let status = try await service.status()
      connected = Set([status.isConnected ? .instagram : nil, status.facebook == nil ? nil : .facebook].compactMap(\.self))
      facebook = status.facebook == nil ? Page.none : status.isFacebookExpired ? .expired : .on
      let listed = Set(orders.map(\.id))
      for entry in waiting {
        // As it is after what was just heard.
        guard let entry = try await stored(entry.id, in: store) else { continue }
        try await handOver(entry, listed: listed, to: service, library, now: now)
        if Task.isCancelled { return }
      }
    } catch { mark(waiting, Self.problem(error)) }
  }

  private func stored(_ id: UUID, in store: ReelStore) async throws -> ReelEntry? {
    ReelEntry.group(try await store.reels().filter { $0.id == id }, try await store.posts()).first
  }

  private func handOver(
    _ entry: ReelEntry, listed: Set<UUID>, to service: ReplyService, _ library: Library, now: Date
  ) async throws {
    let store = library.store
    guard !recalling.contains(entry.id) else { return }
    current = entry.id
    defer { current = nil }
    problems[entry.id] = nil
    var left: [Post] = []
    for post in entry.posts where post.status == .scheduled && post.platform.isPublishedByService {
      if listed.contains(post.id) && post.delivery.deliveredAt != nil { continue }
      if post.isTooLate(at: now) {
        // The service answers from the same store, and never had it. So it never went out, and it is too late for it to.
        if post.isHandedOver { try await store.absorb([.missed(post)], at: now) }
      } else {
        left.append(post)
      }
    }
    if let missing = left.first(where: { !connected.contains($0.platform) }) {
      problems[entry.id] = .notConnected(missing.platform)
      left.removeAll { !connected.contains($0.platform) }
    }
    guard let due = left.compactMap(\.scheduledAt).max() else { return }
    guard due.timeIntervalSince(now) < Self.earliest else {
      problems[entry.id] = .tooEarly
      return
    }
    // The Mac may not go to sleep by itself in the middle of this.
    let activity = ProcessInfo.processInfo.beginActivity(
      options: [.idleSystemSleepDisabled, .suddenTerminationDisabled], reason: "Handing over a reel")
    defer {
      ProcessInfo.processInfo.endActivity(activity)
      steps[entry.id] = nil
    }
    do {
      let upload = try await send(entry.reel, due: due, to: service, library)
      for post in left {
        try Task.checkCancellation()
        guard let order = post.order(for: entry.reel, upload) else { continue }
        guard !recalling.contains(entry.id) else { return }
        try await store.markSent(post, at: now)
        try await service.deliver(post.id, order)
        try await store.absorb([.taken(post)], at: .now)
      }
    } catch ServiceError.refused("no file") {
      try await sendAgain(entry.reel, in: store)
    } catch ServiceError.full {
      problems[entry.id] = .full
    } catch let error as ServiceError where error != .conflict {
      throw error  // the others would meet the same
    } catch {
      if !Task.isCancelled { problems[entry.id] = Self.problem(error) }
    }
  }

  /// Another platform was finished with the files, or the service is new. It can also take a minute until what was just
  /// sent is seen everywhere, so not at the first word.
  private func sendAgain(_ reel: Reel, in store: ReelStore) async throws {
    guard var upload = try await store.upload(of: reel.id) else { return }
    upload.misses += 1
    try await store.save(upload.misses < 3 ? upload : nil, of: reel.id)
  }

  /// Goes on from the last piece that arrived.
  private func send(_ reel: Reel, due: Date, to service: ReplyService, _ library: Library) async throws -> Upload {
    let (store, media) = (library.store, library.media)
    var upload: Upload
    if let old = try await store.upload(of: reel.id), old.fits(reel, due: due) {
      upload = old
    } else {
      upload = Upload(of: reel, until: due.addingTimeInterval(4 * 86400))
      try await store.save(upload, of: reel.id)
    }
    if upload.isWhole { return upload }

    let file = media.outgoing(reel.id)
    if upload.size == 0 || !FileManager.default.fileExists(atPath: file.path) {
      guard let original = media.url(reel.videoPath) else { throw MediaError.failed }
      let id = reel.id
      steps[id] = .converting(0)
      try await convert(original, file) { done in
        Task { @MainActor in
          if case .converting = self.steps[id] { self.steps[id] = .converting(done) }
        }
      }
      upload.size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
      upload.done = 0
      try await store.save(upload, of: reel.id)
    }
    if let name = upload.cover, let path = reel.coverPath, let cover = media.url(path) {
      let bytes = try Data(contentsOf: cover)
      for (number, start) in stride(from: 0, to: bytes.count, by: Upload.piece).enumerated() {
        let piece = Data(bytes[start..<min(start + Upload.piece, bytes.count)])
        try await service.put(piece, number, of: name, until: upload.until)
      }
      try await service.finish(name, size: bytes.count, type: "image/jpeg", until: upload.until)
    }
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    try handle.seek(toOffset: UInt64(upload.done * Upload.piece))
    while upload.done < upload.pieces {
      try Task.checkCancellation()
      steps[reel.id] = .uploading(upload.progress)
      guard let piece = try handle.read(upToCount: Upload.piece) else { throw MediaError.failed }
      try await service.put(piece, upload.done, of: upload.video, until: upload.until)
      upload.done += 1
      try await store.save(upload, of: reel.id)
    }
    try await service.finish(upload.video, size: upload.size, type: "video/mp4", until: upload.until)
    upload.isWhole = true
    try await store.save(upload, of: reel.id)
    try? FileManager.default.removeItem(at: file)
    return upload
  }

  private func mark(_ entries: [ReelEntry], _ problem: Problem) {
    for entry in entries where entry.posts.contains(where: { $0.status == .scheduled && $0.delivery.deliveredAt == nil }) {
      problems[entry.id] = problem
    }
  }

  private static func problem(_ error: any Error) -> Problem {
    switch error {
    case ServiceError.offline: .offline
    case is ServiceError, is SecretError: .service
    case MediaError.noSpace: .noSpace
    default: .video
    }
  }

  // MARK: What the user asks for

  /// After this returns, nothing of this reel will go out. Throws when that cannot be promised, and then nothing changed
  /// here either.
  func recall(_ entry: ReelEntry, in library: Library) async throws {
    let store = library.store
    recalling.insert(entry.id)
    defer { recalling.remove(entry.id) }
    if current == entry.id {
      work?.cancel()
      await work?.value
    }
    guard let entry = try await stored(entry.id, in: store) else { return }
    let sent = entry.posts.filter(\.isHandedOver)
    if !sent.isEmpty {
      var recalled: [UUID] = []
      do {
        for post in sent {
          try await take(back: post, in: store)
          recalled.append(post.id)
        }
      } catch {
        // One is already on its way. The others stay approved, so they need a new order to go out.
        try await store.approveAgain(recalled, at: .now)
        throw error
      }
      try await store.markRecalled(recalled)
    }
    try await dropFiles(of: entry.id, in: store)
    try? FileManager.default.removeItem(at: library.media.outgoing(entry.id))
    problems[entry.id] = nil
  }

  /// Also what was only partly sent: it would hold the free space for a month.
  private func dropFiles(of reel: UUID, in store: ReelStore) async throws {
    guard let upload = try await store.upload(of: reel) else { return }
    if let service = try? await replies.service(store) {
      try? await service.drop(upload.video, pieces: upload.pieces)
      if let cover = upload.cover { try? await service.drop(cover, pieces: 8) }
    }
    try await store.save(Upload?.none, of: reel)
  }

  /// One platform of a reel that is already out on another. The rest stay as they are.
  func stop(_ post: Post, in library: Library) async throws {
    let store = library.store
    recalling.insert(post.reelID)
    defer { recalling.remove(post.reelID) }
    if current == post.reelID {
      work?.cancel()
      await work?.value
    }
    guard let post = try await store.posts().first(where: { $0.id == post.id }) else { return }
    if post.isHandedOver {
      try await take(back: post, in: store)
      try await store.markRecalled([post.id])
    }
    try await store.dropPost(post.id)
  }

  /// The user looked at the platform, because nobody knew whether the post is there.
  func settle(_ post: Post, wasPublished: Bool, in library: Library) async throws {
    if !wasPublished && post.platform.isPublishedByService {
      guard let service = try await replies.service(library.store) else { throw ServiceError.notOurs }
      guard try await isCancelled(post, at: service, sure: true) else {
        // The platform says it is there after all.
        try await library.store.absorb(try await service.orders().posts, at: .now)
        throw StoreError.changed
      }
    }
    try await library.store.apply(wasPublished ? .confirmPublished : .confirmNotPublished, to: post.id, at: .now)
  }

  /// Returning means it will not go out.
  private func take(back post: Post, in store: ReelStore) async throws {
    if post.platform == .youtube { return try await takeBackFromYouTube(post, in: store) }
    guard let service = try await replies.service(store) else { throw ServiceError.notOurs }
    guard try await isCancelled(post, at: service) else {
      if let orders = try? await service.orders().posts { try await store.absorb(orders, at: .now) }
      throw StoreError.notEditable
    }
  }

  /// false: it has started, or is out.
  private func isCancelled(_ post: Post, at service: ReplyService, sure: Bool = false) async throws -> Bool {
    do {
      try await service.cancel(post.id, attempt: post.attempt, sure: sure)
      return true
    } catch {
      if error == .conflict { return false }
      throw error
    }
  }

  // MARK: YouTube. It takes the whole video before the time, and makes it public by itself.

  private func youTubeKeys() throws -> YouTubeKeys? {
    try secrets.get(.youtube).flatMap { try? JSONDecoder().decode(YouTubeKeys.self, from: Data($0.utf8)) }
  }

  /// Opens the user's browser for Google's own page, and waits for it to come back. The password never comes near here.
  func connectYouTube(clientID: String, clientSecret: String, open: @escaping @Sendable (URL) -> Void) async throws {
    let keys = YouTubeKeys(clientID: clientID, clientSecret: clientSecret)
    let back = try SignInReturn()
    let (state, verifier) = (back.state, back.verifier)
    let answer = await back.code { address in
      open(YouTube.signInPage(clientID: keys.clientID, redirect: address, state: state, verifier: verifier))
    }
    guard let answer else { throw YouTubeError.refused("not finished") }
    let done = try await YouTube.finishSignIn(
      keys, code: answer.code, redirect: answer.redirect, verifier: verifier, http: http)
    try secrets.set(String(decoding: JSONEncoder().encode(done), as: UTF8.self), for: .youtube)
    channel = done.channel
  }

  func disconnectYouTube() throws {
    try secrets.remove(.youtube)
    channel = nil
  }

  private func runYouTube(_ library: Library, now: Date) async {
    let store = library.store
    guard let read = try? await store.library(at: now) else { return }
    let waiting = ReelEntry.group(read.reels, read.posts).compactMap { entry in
      entry.posts.first { $0.platform == .youtube && ($0.status == .scheduled || $0.status == .unknown) }.map { (entry.reel, $0) }
    }.sorted { ($0.1.scheduledAt ?? .distantFuture) < ($1.1.scheduledAt ?? .distantFuture) }
    youTubeProblems = [:]
    guard !waiting.isEmpty else { return }
    func mark(_ problem: Problem) {
      for (reel, post) in waiting where post.delivery.deliveredAt == nil { youTubeProblems[reel.id] = problem }
    }
    do {
      guard let keys = try youTubeKeys() else { return mark(.notConnected(.youtube)) }
      let youtube = try await YouTube(keys, http: http)
      for (reel, post) in waiting {
        if Task.isCancelled { return }
        guard !recalling.contains(reel.id) else { continue }
        current = reel.id
        defer {
          current = nil
          steps[reel.id] = nil
        }
        do { try await handToYouTube(reel, post, youtube, library, now: now) } catch YouTubeError.refused {
          youTubeProblems[reel.id] = .youTubeRefused
        } catch is CocoaError { youTubeProblems[reel.id] = .video }
      }
    } catch {
      switch error {
      case YouTubeError.expired: mark(.youTubeExpired)
      case YouTubeError.usedUp: mark(.youTubeUsedUp)
      case YouTubeError.offline: mark(.offline)
      case is CancellationError: break
      default: mark(.youTubeRefused)
      }
    }
  }

  private func handToYouTube(_ reel: Reel, _ post: Post, _ youtube: YouTube, _ library: Library, now: Date) async throws {
    let store = library.store
    var upload = try await store.youTubeUpload(of: post.id)
    if let old = upload, old.attempt != post.attempt {
      // An earlier try. If it left a video, that one is used or taken away: two would be the same reel twice.
      if let id = try await video(of: old, youtube), try await youtube.state(of: id) == .isPublic {
        try await store.markSent(post, at: now)
        try await store.absorb([.at(post, .published, id: id, url: "https://www.youtube.com/shorts/\(id)")], at: now)
        return
      } else if let id = try await video(of: old, youtube) {
        try await youtube.delete(id)
      }
      try await store.save(YouTubeUpload?.none, of: post.id)
      upload = nil
    }
    if let id = upload?.videoID { return try await follow(post, id, youtube, store, now: now) }
    // Not known by its number, so nobody can look at it but the user.
    guard post.status == .scheduled else { return }
    let file = library.media.url(reel.videoPath)
    let size = file.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
    var place = upload ?? YouTubeUpload(attempt: post.attempt, size: size)
    if post.isTooLate(at: now) && !place.isLastSent {
      // Without its last piece there is no video, and it is too late for one.
      if post.isHandedOver { try await store.absorb([.missed(post)], at: now) }
      return
    }
    guard let file, size > 0 else { throw CocoaError(.fileNoSuchFile) }

    if place.session == nil {
      let due = post.scheduledAt.flatMap { $0 > now.addingTimeInterval(60) ? $0 : nil }
      place.session = try await youtube.start(reel, size: size, due: due)
      try await store.save(place, of: post.id)
    }
    guard let session = place.session else { return }
    try await store.markSent(post, at: now)
    let activity = ProcessInfo.processInfo.beginActivity(
      options: [.idleSystemSleepDisabled, .suddenTerminationDisabled], reason: "Uploading to YouTube")
    defer { ProcessInfo.processInfo.endActivity(activity) }

    do {
      // Always asked first: the last answer may have been lost, with the video already there.
      var progress = try await youtube.send(nil, at: 0, of: size, to: session)
      let handle = try FileHandle(forReadingFrom: file)
      defer { try? handle.close() }
      while case .arrived(let offset) = progress {
        try Task.checkCancellation()
        guard !recalling.contains(reel.id) else { throw CancellationError() }
        steps[reel.id] = .toYouTube(Double(offset) / Double(size))
        try handle.seek(toOffset: UInt64(offset))
        guard let piece = try handle.read(upToCount: YouTube.piece), !piece.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        if offset + piece.count >= size && !place.isLastSent {
          place.isLastSent = true  // before it goes, whatever comes back
          try await store.save(place, of: post.id)
        }
        progress = try await youtube.send(piece, at: offset, of: size, to: session)
      }
      guard case .complete(let id) = progress else { return }
      place.videoID = id
      try await store.save(place, of: post.id)
      try await store.absorb([.at(post, .waiting, id: id)], at: .now)
      if let path = reel.coverPath, let cover = library.media.url(path), let jpeg = try? Data(contentsOf: cover) {
        try? await youtube.setCover(jpeg, of: id)
      }
      if let late = try await store.posts().first(where: { $0.id == post.id }) {
        try await follow(late, id, youtube, store, now: now)
      }
    } catch YouTubeError.missing {
      // The place for the bytes ran out. With the last piece sent, the video may be there all the same.
      if place.isLastSent {
        try await store.absorb([.lost(post)], at: now)
      } else {
        try await store.save(YouTubeUpload?.none, of: post.id)
      }
    }
  }

  /// After its time: is it public?
  private func follow(_ post: Post, _ id: String, _ youtube: YouTube, _ store: ReelStore, now: Date) async throws {
    if post.status == .scheduled && post.delivery.deliveredAt == nil {
      try await store.absorb([.at(post, .waiting, id: id)], at: now)
    }
    guard let due = post.scheduledAt, due <= now else { return }
    let url = "https://www.youtube.com/shorts/\(id)"
    switch try await youtube.state(of: id) {
    case .isPublic: try await store.absorb([.at(post, .published, id: id, url: url)], at: now)
    case .missing: try await store.absorb([.at(post, .failed, id: id, error: "not published")], at: now)
    case .rejected: try await store.absorb([.at(post, .failed, id: id, error: "video")], at: now)
    case .isPrivate:
      // It takes a while. After that YouTube is keeping it private, and only the user can change that, there.
      guard now.timeIntervalSince(due) > 3600 else { return }
      try await store.absorb(
        [.at(post, .unknown, id: id, url: "https://studio.youtube.com/video/\(id)/edit", error: "private")], at: now)
    }
  }

  private func takeBackFromYouTube(_ post: Post, in store: ReelStore) async throws {
    guard let upload = try await store.youTubeUpload(of: post.id), upload.attempt == post.attempt else { return }
    guard let keys = try youTubeKeys() else { throw YouTubeError.expired }
    let youtube = try await YouTube(keys, http: http)
    let id = try await video(of: upload, youtube)
    if let id {
      if try await youtube.state(of: id) == .isPublic {
        try await store.absorb([.at(post, .published, id: id, url: "https://www.youtube.com/shorts/\(id)")], at: .now)
        throw StoreError.notEditable
      }
      try await youtube.delete(id)
    }
    try await store.save(YouTubeUpload?.none, of: post.id)
  }

  /// The video an upload left, if it left one. Throws when that cannot be known.
  private func video(of upload: YouTubeUpload, _ youtube: YouTube) async throws -> String? {
    if let id = upload.videoID { return id }
    // Without its last piece no video is made.
    guard upload.isLastSent, let session = upload.session else { return nil }
    guard case .complete(let id) = try await youtube.send(nil, at: 0, of: upload.size, to: session) else { return nil }
    return id
  }

  func connectFacebook(token: String, page: String, in store: ReelStore) async throws {
    guard let service = try await replies.service(store) else { throw ServiceError.notOurs }
    _ = try await service.connectFacebook(token: token, page: page)
    connected.insert(.facebook)
    facebook = .on
    await replies.refresh(in: store)
  }

  func disconnectFacebook(in store: ReelStore) async throws {
    try await replies.service(store)?.disconnectFacebook()
    connected.remove(.facebook)
    facebook = Page.none
    await replies.refresh(in: store)
  }
}
