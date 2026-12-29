import Foundation
import Observation
import ReelStudioCore

/// Hands approved reels to the customer's service and to YouTube, and hears what came of them. They publish at the time;
/// this Mac never does.
@MainActor @Observable
final class Publisher {
  enum Step: Equatable {
    case uploading(Double)
    case toYouTube(Double)
    /// Another one is going up.
    case waiting
  }
  /// Why a reel is not handed over yet.
  enum Problem: Hashable, CaseIterable {
    static let allCases: [Problem] =
      [.noService, .offline, .service, .oldService, .full, .youTubeUsedUp, .youTubeRefused, .youTubeExpired, .youTubeUnseen, .noSpace, .video, .tooEarly]
      + Platform.allCases.filter(\.isAutomatic).flatMap { [.notConnected($0), .otherAccount($0)] }
    case noService, offline
    /// The service answers with an error.
    case service
    /// It is older than what this post needs.
    case oldService
    /// No free space left at the service.
    case full
    case youTubeUsedUp, youTubeRefused, youTubeExpired
    /// It is on the channel and its time came, and the channel cannot be asked.
    case youTubeUnseen
    case noSpace, video
    /// The service keeps files for about a month.
    case tooEarly
    case notConnected(Platform)
    /// It was approved for another account than the one connected now.
    case otherAccount(Platform)
  }

  /// Only their uploads wait for each other, piece by piece, so a long one does not hold a reel that is due sooner.
  enum Lane: CaseIterable { case service, youTube }

  /// By reel.
  private(set) var steps: [UUID: Step] = [:]
  private(set) var problems: [UUID: Problem] = [:]
  /// The same for YouTube, which goes its own way.
  private(set) var youTubeSteps: [UUID: Step] = [:]
  private(set) var youTubeProblems: [UUID: Problem] = [:]
  /// The channel reels go to. nil: not connected, and then YouTube is not offered.
  private(set) var channel: String?
  /// Where the service can publish now, and whose account that is.
  private(set) var connected: [Platform: String] = [:]
  /// Closing the app now would stop it.
  var isUploading: Bool { !steps.isEmpty || !youTubeSteps.isEmpty }
  /// The Facebook page, once the service has been asked. nil: not asked yet.
  private(set) var facebook: Page?
  enum Page: Equatable { case none, on, expired }
  /// Its name, so that a wrong page is seen.
  private(set) var facebookName: String?
  /// Google does not show the channel's history yet: it wants a permission of its own.
  private(set) var lacksYouTubeHistory = false

  static let earliest: TimeInterval = 30 * 86400
  @ObservationIgnored private let replies: Replies
  @ObservationIgnored private let secrets: SecretStore
  @ObservationIgnored private let http: HTTP
  @ObservationIgnored private var work: [Lane: Task<Void, Never>] = [:]
  /// The reel being handed over now.
  @ObservationIgnored private var current: [Lane: UUID] = [:]
  /// When what each lane is sending is due.
  @ObservationIgnored private var sending: [Lane: Date] = [:]
  /// A piece is on the line.
  @ObservationIgnored private var isLineBusy = false
  /// Being taken back: nothing of these is sent.
  @ObservationIgnored private var recalling: Set<UUID> = []

  init(replies: Replies, secrets: SecretStore = SecretStore(), http: @escaping HTTP = Web.http) {
    (self.replies, self.secrets, self.http) = (replies, secrets, http)
    channel = (try? youTubeKeys())?.channel
  }

  // MARK: Every minute

  /// Hears the results, then hands over what is waiting. One at a time: a long upload is not started twice.
  func step(in library: Library, _ lanes: [Lane] = Lane.allCases, now: Date = .now) async {
    let running = lanes.map { lane in
      if let task = work[lane] { return task }
      let task = Task {
        switch lane {
        case .service: await run(library, now: now)
        case .youTube: await runYouTube(library, now: now)
        }
        work[lane] = nil
      }
      work[lane] = task
      return task
    }
    for task in running { await task.value }
  }

  /// Two uploads at once would fill the customer's line. Before every piece: the one that is due sooner goes on, and the
  /// other waits. Whoever calls it sets `isLineBusy` back after the piece.
  private func takeLine(_ lane: Lane, for reel: UUID) async throws {
    func isNext() -> Bool {
      let other: Lane = lane == .service ? .youTube : .service
      guard !isLineBusy, let mine = sending[lane] else { return false }
      return sending[other].map { mine < $0 || (mine == $0 && lane == .service) } ?? true
    }
    while !isNext() {
      if lane == .service { steps[reel] = .waiting } else { youTubeSteps[reel] = .waiting }
      try await Task.sleep(for: .milliseconds(100))
    }
    isLineBusy = true
  }

  /// Nothing of this reel is on its way when this returns.
  private func halt(_ reel: UUID) async {
    for lane in Lane.allCases where current[lane] == reel {
      work[lane]?.cancel()
      await work[lane]?.value
    }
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
      note(status)
      try await store.know(connected)
      let listed = Set(orders.map(\.id))
      for entry in waiting {
        // As it is after what was just heard.
        guard let entry = try await stored(entry.id, in: store) else { continue }
        if status.version < entry.reel.neededService(on: entry.draft.platforms) {
          problems[entry.id] = .oldService
          continue
        }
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
    current[.service] = entry.id
    defer { current[.service] = nil }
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
    // Two missing numbers are not the same account.
    func isForWhoIsConnected(_ post: Post) -> Bool { connected[post.platform].map { $0 == post.account } ?? false }
    if let other = left.first(where: { !isForWhoIsConnected($0) }) {
      problems[entry.id] = connected[other.platform] == nil ? .notConnected(other.platform) : .otherAccount(other.platform)
      left.removeAll { !isForWhoIsConnected($0) }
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
    } catch ServiceError.refused {
      problems[entry.id] = .service  // this one's own: the others go on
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
      try await dropFiles(of: reel.id, in: store)
      upload = Upload(of: reel, until: due.addingTimeInterval(4 * 86400))
      try await store.save(upload, of: reel.id)
    }
    if upload.isWhole { return upload }
    sending[.service] = due
    defer { sending[.service] = nil }

    if reel.isCarousel {
      for (index, (name, path)) in zip(upload.images, upload.imagePaths).enumerated().dropFirst(upload.done) {
        try await takeLine(.service, for: reel.id)
        defer { isLineBusy = false }
        try Task.checkCancellation()
        steps[reel.id] = .uploading(Double(index) / Double(upload.images.count))
        guard let picture = media.url(path) else { throw MediaError.failed }
        try await put(try Data(contentsOf: picture), as: name, until: upload.until, to: service)
        upload.done = index + 1
        try await store.save(upload, of: reel.id)
      }
      upload.isWhole = true
      try await store.save(upload, of: reel.id)
      return upload
    }
    // As it is. The app's own copy never changes, so it can go on from any piece.
    guard let file = media.url(reel.videoPath) else { throw MediaError.failed }
    if upload.size == 0 {
      upload.size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
      try await store.save(upload, of: reel.id)
    }
    if let name = upload.cover, let path = reel.coverPath, let cover = media.url(path) {
      try await takeLine(.service, for: reel.id)
      defer { isLineBusy = false }
      steps[reel.id] = .uploading(upload.progress)
      try await put(try Data(contentsOf: cover), as: name, until: upload.until, to: service)
    }
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    try handle.seek(toOffset: UInt64(upload.done * Upload.piece))
    while upload.done < upload.pieces {
      try await takeLine(.service, for: reel.id)
      defer { isLineBusy = false }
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
    return upload
  }

  private func put(_ picture: Data, as name: String, until: Date, to service: ReplyService) async throws {
    for (number, start) in stride(from: 0, to: picture.count, by: Upload.piece).enumerated() {
      try await service.put(Data(picture[start..<min(start + Upload.piece, picture.count)]), number, of: name, until: until)
    }
    try await service.finish(name, size: picture.count, type: "image/jpeg", until: until)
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
  /// `forEditing`: what went up stays there, so a changed caption does not send the video again.
  func recall(_ entry: ReelEntry, in library: Library, forEditing: Bool = false) async throws {
    let store = library.store
    recalling.insert(entry.id)
    defer { recalling.remove(entry.id) }
    await halt(entry.id)
    guard let entry = try await stored(entry.id, in: store) else { return }
    var sent: [Post] = []
    for post in entry.posts where try await isAway(post, in: store) { sent.append(post) }
    var isKept = forEditing
    if !sent.isEmpty {
      var recalled: [UUID] = []
      do {
        for post in sent {
          isKept = try await take(back: post, in: store, keepingFiles: forEditing) && isKept
          recalled.append(post.id)
        }
      } catch {
        // One is already on its way. The others stay approved, so they need a new order to go out.
        try await store.approveAgain(recalled, at: .now)
        throw error
      }
      try await store.markRecalled(recalled)
    }
    if !isKept { try await dropFiles(of: entry.id, in: store) }
    (problems[entry.id], youTubeProblems[entry.id]) = (nil, nil)
  }

  /// Something of it left this Mac, and can still go out.
  private func isAway(_ post: Post, in store: ReelStore) async throws -> Bool {
    if post.isHandedOver { return true }
    guard post.platform == .youtube, post.status == .scheduled else { return false }
    return try await store.youTubeUpload(of: post.id) != nil
  }

  /// Also what was only partly sent: it would hold the free space for a month.
  private func dropFiles(of reel: UUID, in store: ReelStore) async throws {
    guard let upload = try await store.upload(of: reel) else { return }
    if let service = try? await replies.service(store) {
      for name in upload.images { try? await service.drop(name, pieces: 4) }
      if upload.images.isEmpty { try? await service.drop(upload.video, pieces: upload.pieces) }
      if let cover = upload.cover { try? await service.drop(cover, pieces: 8) }
    }
    try await store.save(Upload?.none, of: reel)
  }

  /// One platform of a reel that is already out on another. The rest stay as they are.
  func stop(_ post: Post, in library: Library) async throws {
    let store = library.store
    recalling.insert(post.reelID)
    defer { recalling.remove(post.reelID) }
    await halt(post.reelID)
    guard let post = try await store.posts().first(where: { $0.id == post.id }) else { return }
    if try await isAway(post, in: store) {
      try await take(back: post, in: store)
      try await store.markRecalled([post.id])
    }
    try await store.dropPost(post.id)
  }

  /// The user looked at the platform, because nobody knew whether the post is there.
  func settle(_ post: Post, wasPublished: Bool, in library: Library) async throws {
    if !wasPublished && post.platform == .youtube { try await clearFromYouTube(post, in: library.store) }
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
  /// Returns whether its files are still at the service.
  @discardableResult
  private func take(back post: Post, in store: ReelStore, keepingFiles: Bool = false) async throws -> Bool {
    if post.platform == .youtube {
      try await takeBackFromYouTube(post, in: store)
      return keepingFiles  // they were never there
    }
    guard let service = try await replies.service(store) else { throw ServiceError.notOurs }
    do { return try await service.cancel(post.id, attempt: post.attempt, keep: keepingFiles) } catch ServiceError.conflict {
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
  /// Without the two from Google, the ones from the last time are used.
  func connectYouTube(
    clientID: String, clientSecret: String, in store: ReelStore, open: @escaping @Sendable (URL) -> Void
  ) async throws {
    let typed = YouTubeKeys(clientID: clientID, clientSecret: clientSecret)
    let keys = typed.clientID.isEmpty && typed.clientSecret.isEmpty ? try youTubeKeys() ?? typed : typed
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
    try await store.know([.youtube: done.channelID])
    try await store.set(Date?.none, for: .numbersChannelAt)  // its history may be allowed now
  }

  /// Views and the rest, from the channel itself.
  func pullYouTubeNumbers(to store: ReelStore, now: Date = .now) async {
    guard let keys = try? youTubeKeys(), (try? await store.isTimeForYouTube(keys.channelID, at: now)) == true,
      let youtube = try? await YouTube(keys, http: http), let numbers = try? await youtube.numbers(at: now)
    else { return }  // again in half an hour
    try? await store.absorbYouTube(numbers, of: keys.channelID, at: now)
    do {
      let past = try await youtube.past(from: try await store.lastPastDay(.youtube), at: now)
      try await store.absorb({ var all = AccountNumbers(); all.past = past; return all }())
      lacksYouTubeHistory = false
    } catch {
      if case YouTubeError.refused = error { lacksYouTubeHistory = true }
    }
  }

  func disconnectYouTube() throws {
    try secrets.remove(.youtube)
    channel = nil
  }

  private func runYouTube(_ library: Library, now began: Date) async {
    let (store, start) = (library.store, Date.now)
    // An upload can take hours, and what was in time when it started may be too late when it ends.
    let clock = { began.addingTimeInterval(Date.now.timeIntervalSince(start)) }
    guard let read = try? await store.library(at: began) else { return }
    let waiting = ReelEntry.group(read.reels, read.posts).filter { Self.youTubePost(of: $0) != nil }
      .sorted { ($0.draft.scheduledAt ?? .distantFuture) < ($1.draft.scheduledAt ?? .distantFuture) }
    youTubeProblems = youTubeProblems.filter { id, _ in waiting.contains { $0.id == id } }
    guard !waiting.isEmpty else { return }
    var left = waiting
    func mark(_ problem: Problem, _ entries: [ReelEntry]) {
      for entry in entries { youTubeProblems[entry.id] = Self.youTubePost(of: entry).flatMap { Self.seen(problem, for: $0, at: clock()) } }
    }
    do {
      guard let keys = try youTubeKeys() else { return mark(.notConnected(.youtube), waiting) }
      try await store.know([.youtube: keys.channelID])
      let youtube = try await YouTube(keys, http: http)
      for entry in waiting {
        // As it is now: the one before may have taken an hour.
        guard let entry = try await stored(entry.id, in: store), let post = Self.youTubePost(of: entry) else { continue }
        if Task.isCancelled { return }
        guard !recalling.contains(entry.id) else { continue }
        current[.youTube] = entry.id
        defer { (current[.youTube], youTubeSteps[entry.id]) = (nil, nil) }
        do {
          defer { left.removeAll { $0.id == entry.id } }
          try await handToYouTube(entry.reel, post, youtube, keys, library, clock)
          youTubeProblems[entry.id] = nil
        } catch {
          if Task.isCancelled { return }
          switch error {
          // The others would meet the same.
          case YouTubeError.offline, YouTubeError.expired:
            left.insert(entry, at: 0)
            throw error
          case YouTubeError.usedUp: mark(.youTubeUsedUp, [entry])
          case YouTubeError.otherChannel: mark(.otherAccount(.youtube), [entry])
          case is YouTubeError: mark(.youTubeRefused, [entry])
          default: mark(.video, [entry])
          }
        }
      }
    } catch {
      if Task.isCancelled { return }
      switch error {
      case YouTubeError.expired: mark(.youTubeExpired, left)
      case YouTubeError.offline: mark(.offline, left)
      default: mark(.youTubeRefused, left)
      }
    }
  }

  private static func youTubePost(of entry: ReelEntry) -> Post? {
    entry.posts.first { $0.platform == .youtube && [.scheduled, .unknown].contains($0.status) }
  }

  /// One that is already on the channel goes out by itself, whatever is wrong here. Only its result is missing.
  private static func seen(_ problem: Problem, for post: Post, at now: Date) -> Problem? {
    guard post.delivery.deliveredAt != nil else { return problem }
    guard post.delivery.externalID != nil, post.scheduledAt.map({ $0 <= now }) ?? false else { return nil }
    return switch problem {
    case .notConnected, .otherAccount, .youTubeExpired: .youTubeUnseen
    default: nil
    }
  }

  private static func watch(_ id: String) -> String { "https://www.youtube.com/shorts/\(id)" }

  private func handToYouTube(
    _ reel: Reel, _ post: Post, _ youtube: YouTube, _ keys: YouTubeKeys, _ library: Library, _ clock: () -> Date
  ) async throws {
    let store = library.store
    var upload = try await store.youTubeUpload(of: post.id)
    if let upload, upload.mayHaveVideo, upload.channelID != keys.channelID { throw YouTubeError.otherChannel(upload.channel) }
    if let old = upload, old.attempt != post.attempt {
      // An earlier try. If it left a video, that one is used or taken away: two would be the same reel twice.
      do {
        if let id = try await clear(old, of: post, youtube, store) { return try await isOut(post, id, in: store, at: clock()) }
      } catch YouTubeError.missing {
        // Nobody can say whether it did, but the user.
        try await store.markSent(post, at: clock())
        try await store.absorb([.lost(post)], at: clock())
        return
      }
      upload = nil
    }
    if let id = upload?.videoID { return try await follow(post, id, youtube, store, now: clock()) }
    // Not known by its number, so nobody can look at it but the user.
    guard post.status == .scheduled else { return }
    guard post.account == keys.channelID else { throw YouTubeError.otherChannel("") }
    if post.isTooLate(at: clock()) && upload?.isLastSent != true {
      // Without its last piece there is no video, and it is too late for one.
      return try await miss(post, in: store, at: clock())
    }
    guard let file = library.media.url(reel.videoPath),
      let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size > 0
    else { throw CocoaError(.fileNoSuchFile) }
    var place = upload ?? YouTubeUpload(attempt: post.attempt, size: size, for: keys)
    if place.session == nil {
      let due = post.scheduledAt.flatMap { $0 > clock().addingTimeInterval(60) ? $0 : nil }
      place.session = try await youtube.start(reel, size: size, due: due)
      try await store.save(place, of: post.id)
    }
    guard let session = place.session else { return }
    try await store.markSent(post, at: clock())
    let activity = ProcessInfo.processInfo.beginActivity(
      options: [.idleSystemSleepDisabled, .suddenTerminationDisabled], reason: "Uploading to YouTube")
    defer { ProcessInfo.processInfo.endActivity(activity) }
    sending[.youTube] = post.scheduledAt ?? clock()
    defer { sending[.youTube] = nil }

    do {
      // Always asked first: the last answer may have been lost, with the video already there.
      var progress = try await youtube.send(nil, at: 0, of: size, to: session)
      let handle = try FileHandle(forReadingFrom: file)
      defer { try? handle.close() }
      while case .arrived(let offset) = progress {
        try await takeLine(.youTube, for: reel.id)
        defer { isLineBusy = false }
        try Task.checkCancellation()
        guard !recalling.contains(reel.id) else { throw CancellationError() }
        // YouTube makes a video whose time has passed public at once, so the rest of a late one stays here.
        if post.isTooLate(at: clock()) { return try await miss(post, in: store, at: clock()) }
        youTubeSteps[reel.id] = .toYouTube(Double(offset) / Double(size))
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
      try await store.absorb([.at(post, .waiting, id: id)], at: clock())
      if let path = reel.coverPath, let cover = library.media.url(path), let jpeg = try? Data(contentsOf: cover) {
        try? await youtube.setCover(jpeg, of: id)
      }
      if let late = try await store.posts().first(where: { $0.id == post.id }) {
        try await follow(late, id, youtube, store, now: clock())
      }
    } catch YouTubeError.missing {
      // The place for the bytes ran out. With the last piece sent, the video may be there all the same.
      if place.isLastSent {
        try await store.absorb([.lost(post)], at: clock())
      } else {
        try await store.save(YouTubeUpload?.none, of: post.id)
      }
    }
  }

  private func miss(_ post: Post, in store: ReelStore, at now: Date) async throws {
    try await store.absorb([.missed(post)], at: now)  // one that was never sent, the store calls missed by itself
    try await store.save(YouTubeUpload?.none, of: post.id)
  }

  private func isOut(_ post: Post, _ id: String, in store: ReelStore, at now: Date) async throws {
    if post.status == .scheduled { try await store.markSent(post, at: now) }
    try await store.absorb([.at(post, .published, id: id, url: Self.watch(id))], at: now)
  }

  /// After its time: is it public?
  private func follow(_ post: Post, _ id: String, _ youtube: YouTube, _ store: ReelStore, now: Date) async throws {
    if post.status == .scheduled && post.delivery.deliveredAt == nil {
      try await store.absorb([.at(post, .waiting, id: id)], at: now)
    }
    guard let due = post.scheduledAt, due <= now else { return }
    switch try await youtube.state(of: id) {
    case .isPublic: try await isOut(post, id, in: store, at: now)
    case .missing: try await store.absorb([.at(post, .failed, id: id, error: "gone")], at: now)
    case .rejected: try await store.absorb([.at(post, .failed, id: id, error: "rejected")], at: now)
    case .isPrivate:
      // It takes a while. After that YouTube is keeping it private, and only the user can change that, there.
      guard now.timeIntervalSince(due) > 3600 else { return }
      try await store.absorb(
        [.at(post, .unknown, id: id, url: "https://studio.youtube.com/video/\(id)/edit", error: "private")], at: now)
    }
  }

  /// The upload whatever approval it was for: a video that is there goes out by itself.
  private func takeBackFromYouTube(_ post: Post, in store: ReelStore) async throws {
    guard let upload = try await store.youTubeUpload(of: post.id) else { return }
    guard upload.mayHaveVideo else { return try await store.save(YouTubeUpload?.none, of: post.id) }
    if let id = try await clear(upload, of: post, try await youTube(for: upload), store) {
      try await isOut(post, id, in: store, at: .now)
      throw StoreError.notEditable
    }
  }

  /// The user looked, and it is not public. A video that stayed private could still become so.
  private func clearFromYouTube(_ post: Post, in store: ReelStore) async throws {
    guard let upload = try await store.youTubeUpload(of: post.id) else { return }
    do {
      if let id = try await clear(upload, of: post, try await youTube(for: upload), store) {
        try await isOut(post, id, in: store, at: .now)
        throw StoreError.changed
      }
    } catch YouTubeError.missing where upload.videoID == nil {
      // The right channel was asked and cannot say any more, so what the user saw is all there is.
      try await store.save(YouTubeUpload?.none, of: post.id)
    }
  }

  /// Signed in to the channel that this upload is on. No other can see the video, and would take it for gone.
  private func youTube(for upload: YouTubeUpload) async throws -> YouTube {
    guard let keys = try youTubeKeys() else { throw YouTubeError.expired }
    guard keys.channelID == upload.channelID else { throw YouTubeError.otherChannel(upload.channel) }
    return try await YouTube(keys, http: http)
  }

  /// Deletes what an upload left on the channel. When people see it already it stays, and this is its number.
  private func clear(_ upload: YouTubeUpload, of post: Post, _ youtube: YouTube, _ store: ReelStore) async throws -> String? {
    if let id = try await video(of: upload, youtube) {
      if try await youtube.state(of: id) == .isPublic { return id }
      try await youtube.delete(id)
    }
    try await store.save(YouTubeUpload?.none, of: post.id)
    return nil
  }

  /// The video an upload left, if it left one. Throws when that cannot be known.
  private func video(of upload: YouTubeUpload, _ youtube: YouTube) async throws -> String? {
    if let id = upload.videoID { return id }
    guard upload.isLastSent, let session = upload.session else { return nil }
    guard case .complete(let id) = try await youtube.send(nil, at: 0, of: upload.size, to: session) else { return nil }
    return id
  }

  /// What is connected now, without waiting for the next minute.
  func look(in store: ReelStore) async {
    guard let status = try? await replies.service(store)?.status() else { return }
    note(status)
    try? await store.know(connected)
  }

  private func note(_ status: ReplyStatus) {
    (connected, facebookName) = (status.accounts, status.facebook)
    facebook = status.facebook == nil ? Page.none : status.isFacebookExpired ? .expired : .on
  }

  /// Off the platform, for good.
  func remove(_ post: Post, in library: Library) async throws {
    guard post.canBeRemoved, let id = post.delivery.externalID else { throw StoreError.changed }
    if post.platform == .youtube {
      guard let keys = try youTubeKeys() else { throw YouTubeError.expired }
      // Another channel cannot see it, and would call it gone.
      guard post.account == keys.channelID else { throw YouTubeError.otherChannel("") }
      try await YouTube(keys, http: http).delete(id)
    } else {
      guard let service = try await replies.service(library.store) else { throw ServiceError.missing }
      try await service.removeFromPage(id)
    }
    try await library.store.markRemoved(post.id)
  }

  func disconnectFacebook(in store: ReelStore) async throws {
    try await replies.service(store)?.disconnectFacebook()
    connected[.facebook] = nil
    (facebook, facebookName) = (Page.none, nil)
    await replies.refresh(in: store)
  }
}
