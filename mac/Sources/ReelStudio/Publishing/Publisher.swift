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
  }
  /// Why a reel is not handed over yet.
  enum Problem: Hashable, CaseIterable {
    static let allCases: [Problem] =
      [.noService, .offline, .service, .full, .noSpace, .video, .tooEarly] + Platform.allCases.filter(\.isPublishedByService).map { .notConnected($0) }
    case noService, offline
    /// The service answers with an error.
    case service
    /// No free space left at the service.
    case full
    case noSpace, video
    /// The service keeps files for about a month.
    case tooEarly
    case notConnected(Platform)
  }

  /// By reel.
  private(set) var steps: [UUID: Step] = [:]
  private(set) var problems: [UUID: Problem] = [:]
  /// Where the service can publish now.
  private(set) var connected: Set<Platform> = []
  /// The Facebook page, once the service has been asked. nil: not asked yet.
  private(set) var facebook: Page?
  enum Page: Equatable { case none, on, expired }

  typealias Convert = @Sendable (URL, URL, @escaping @Sendable (Double) -> Void) async throws -> Void

  static let earliest: TimeInterval = 30 * 86400
  @ObservationIgnored private let replies: Replies
  @ObservationIgnored private let convert: Convert
  @ObservationIgnored private var work: Task<Void, Never>?
  /// The reel being handed over now.
  @ObservationIgnored private var current: UUID?
  /// Being taken back: nothing of these is sent.
  @ObservationIgnored private var recalling: Set<UUID> = []

  init(replies: Replies, convert: @escaping Convert = { try await VideoConverter.convert($0, to: $1, progress: $2) }) {
    (self.replies, self.convert) = (replies, convert)
  }

  // MARK: Every minute

  /// Hears the results, then hands over what is waiting. One at a time: a long upload is not started twice.
  func step(in library: Library, now: Date = .now) async {
    if let work { return await work.value }
    let task = Task { await run(library, now: now) }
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
      let isSame = try await store.isSameStore(name)
      try await store.absorb(orders, at: now)
      let status = try await service.status()
      connected = Set([status.isConnected ? .instagram : nil, status.facebook == nil ? nil : .facebook].compactMap(\.self))
      facebook = status.facebook == nil ? Page.none : status.isFacebookExpired ? .expired : .on
      let listed = Set(orders.map(\.id))
      for entry in waiting {
        // As it is after what was just heard.
        guard let entry = try await stored(entry.id, in: store) else { continue }
        try await handOver(entry, listed: listed, isSame: isSame, to: service, library, now: now)
        if Task.isCancelled { return }
      }
    } catch { mark(waiting, Self.problem(error)) }
  }

  private func stored(_ id: UUID, in store: ReelStore) async throws -> ReelEntry? {
    ReelEntry.group(try await store.reels().filter { $0.id == id }, try await store.posts()).first
  }

  private func handOver(
    _ entry: ReelEntry, listed: Set<UUID>, isSame: Bool, to service: ReplyService, _ library: Library, now: Date
  ) async throws {
    let store = library.store
    guard !recalling.contains(entry.id) else { return }
    current = entry.id
    defer { current = nil }
    problems[entry.id] = nil
    var left: [Post] = []
    for post in entry.posts where post.status == .scheduled && post.platform.isPublishedByService {
      if listed.contains(post.id) && post.delivery.deliveredAt != nil { continue }
      if post.isHandedOver, !listed.contains(post.id), !isSame, post.scheduledAt.map({ $0 <= now }) ?? true {
        // The service lost what it knew, and by then this may have gone out.
        try await store.absorb([.lost(post)], at: now)
      } else if post.isTooLate(at: now) {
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
      guard let service = try await replies.service(store) else { throw ServiceError.notOurs }
      var recalled: [UUID] = []
      do {
        for post in sent {
          try await service.cancel(post.id, attempt: post.attempt)
          recalled.append(post.id)
        }
      } catch {
        // One is already on its way. The others stay approved, so they need a new order to go out.
        try await store.approveAgain(recalled, at: .now)
        if error == .conflict {
          if let orders = try? await service.orders().posts { try await store.absorb(orders, at: .now) }
          throw StoreError.notEditable
        }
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
      guard let service = try await replies.service(store) else { throw ServiceError.notOurs }
      // Asked and answered in two steps: GitHub's older compiler crashes on a catch for one case here.
      guard try await isCancelled(post, at: service) else {
        if let orders = try? await service.orders().posts { try await store.absorb(orders, at: .now) }
        throw StoreError.notEditable
      }
      try await store.markRecalled([post.id])
    }
    try await store.dropPost(post.id)
  }

  /// The user looked at the platform, because nobody knew whether the post is there.
  func settle(_ post: Post, wasPublished: Bool, in library: Library) async throws {
    if !wasPublished {
      guard let service = try await replies.service(library.store) else { throw ServiceError.notOurs }
      guard try await isCancelled(post, at: service, sure: true) else {
        // The platform says it is there after all.
        try await library.store.absorb(try await service.orders().posts, at: .now)
        throw StoreError.changed
      }
    }
    try await library.store.apply(wasPublished ? .confirmPublished : .confirmNotPublished, to: post.id, at: .now)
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
