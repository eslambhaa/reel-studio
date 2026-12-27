import Foundation
import Observation
import ReelStudioCore

/// The replies: the words, what they say, and whether the customer's service is doing its work.
@MainActor @Observable
final class Replies {
  enum Stop: CaseIterable {
    /// Instagram no longer takes the key.
    case expired
    /// The service cannot reach Instagram.
    case instagram
    /// It has not looked for comments for a while.
    case silent
    /// It answers, but with older words than the ones on screen.
    case notUpdated
    /// It was installed again from another Mac, or removed.
    case notOurs
  }
  enum State: Equatable {
    case loading, notInstalled, notConnected
    case working(ReplyStatus)
    case stopped(Stop)
    /// This Mac cannot ask it now. The replies do not need this Mac.
    case unknown

    var isWorking: Bool { if case .working = self { true } else { false } }
  }

  private(set) var state = State.loading
  private(set) var rules: [ReplyRule] = []
  private(set) var texts = ReplyTexts()
  /// Newest first.
  private(set) var log: [ReplyLogEntry] = []
  /// What the user gives Meta: two addresses and a word. nil before installing.
  private(set) var forMeta: (webhook: String, privacy: String, word: String)?

  static let logOnScreen = 100
  /// The service looks every five minutes.
  static let silence: TimeInterval = 30 * 60

  @ObservationIgnored private let secrets: SecretStore
  @ObservationIgnored private let http: HTTP
  @ObservationIgnored private let script: @Sendable () -> Data?
  @ObservationIgnored private let pause: @Sendable () async throws -> Void
  @ObservationIgnored private var last: Task<Void, Never>?

  init(
    secrets: SecretStore = SecretStore(), http: @escaping HTTP = Web.http,
    script: @escaping @Sendable () -> Data? = { Replies.bundledScript },
    pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(4)) }
  ) {
    (self.secrets, self.http, self.script, self.pause) = (secrets, http, script, pause)
  }

  nonisolated static var bundledScript: Data? {
    Bundle.main.url(forResource: "worker", withExtension: "js").flatMap { try? Data(contentsOf: $0) }
  }

  // MARK: Keeping up

  /// One at a time, in order, so an older answer never lands on a newer one.
  func refresh(in store: ReelStore, now: Date = .now) async {
    try? await read(store)
    let previous = last
    let task = Task {
      await previous?.value
      state = await check(store, now: now) ?? state
    }
    last = task
    await task.value
  }

  private func read(_ store: ReelStore) async throws {
    rules = try await store.replyRules()
    texts = try await store.setting(.replyTexts, as: ReplyTexts.self) ?? ReplyTexts()
    log = try await store.replyLog(limit: Self.logOnScreen)
  }

  private func service(_ store: ReelStore) async throws -> ReplyService? {
    guard let url = try await store.setting(.serviceAddress, as: URL.self), let keys = try keys() else { return nil }
    let address = url.absoluteString
    forMeta = ("\(address)/webhook", "\(address)/privacy", keys.verify)
    return ReplyService(url: url, syncKey: keys.sync, http: http)
  }

  private func keys() throws -> ServiceKeys? {
    try secrets.get(.replySync).map { try JSONDecoder().decode(ServiceKeys.self, from: Data($0.utf8)) }
  }

  /// nil: our own file could not be read, so nothing new is known.
  private func check(_ store: ReelStore, now: Date) async -> State? {
    do {
      guard let service = try await service(store) else { return .notInstalled }
      let status = try await service.status()
      let wanted = RulesPayload(texts: texts, rules: rules)
      let sent = try await store.setting(.sentRules, as: RulesPayload.self)
      if wanted != sent || status.reels != wanted.reels.count {
        do { try await service.push(wanted) } catch { return .stopped(.notUpdated) }
        try await store.set(wanted, for: .sentRules)
      }
      try await copyLog(from: service, to: store)
      guard status.isConnected else { return .notConnected }
      switch status.problem {
      case .expired: return .stopped(.expired)
      case .unreachable: return .stopped(.instagram)
      case nil: break
      }
      if let seen = status.lastCheck ?? status.connectedAt, now.timeIntervalSince(seen) > Self.silence {
        return .stopped(.silent)
      }
      return .working(status)
    } catch let error as ServiceError {
      return error == .offline ? .unknown : .stopped(.notOurs)
    } catch { return nil }
  }

  private func copyLog(from service: ReplyService, to store: ReelStore) async throws {
    var from = try await store.lastReplyNumber()
    for _ in 0..<5 {  // the rest in a minute
      let page = try await service.log(after: from)
      guard page.last > from else { break }
      try await store.add(page.entries)
      from = page.last
    }
    log = try await store.replyLog(limit: Self.logOnScreen)
  }

  // MARK: What the user changes

  func turn(_ isOn: Bool, _ rule: ReplyRule, in store: ReelStore) async throws {
    try await store.setReplies(isOn, for: rule.id)
    await refresh(in: store)
  }

  func save(_ rule: ReplyRule, in store: ReelStore) async throws {
    try await store.save(rule)
    await refresh(in: store)
  }

  /// An older post only. A reel's word goes from its own page.
  func remove(_ rule: ReplyRule, in store: ReelStore) async throws {
    try await store.deleteOldPost(rule.id)
    await refresh(in: store)
  }

  func save(_ texts: ReplyTexts, in store: ReelStore) async -> Bool {
    guard texts.problems.isEmpty, (try? await store.set(texts, for: .replyTexts)) != nil else { return false }
    await refresh(in: store)
    return true
  }

  /// The account's newest posts, for choosing one to answer on.
  func posts(in store: ReelStore) async throws -> [AccountPost] { try await service(store)?.posts() ?? [] }

  // MARK: Setting up

  /// The user's Cloudflare key is used here and kept nowhere.
  func install(key: String, in store: ReelStore) async throws {
    guard let script = script() else { throw InstallError.refused }
    let keys: ServiceKeys
    if let old = try self.keys() {
      keys = old
    } else {
      keys = ServiceKeys()
      // Before anything is installed with them: a service whose keys are lost has to be connected again.
      try secrets.set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .replySync)
    }
    let url = try await Cloudflare(token: key, http: http, pause: pause).install(script: script, keys: keys)
    try await store.set(url, for: .serviceAddress)
    // It may be a new one, which knows nothing and counts from one.
    try await store.set(RulesPayload?.none, for: .sentRules)
    try await store.forgetReplyLog()
    await refresh(in: store)
  }

  func connect(_ keys: InstagramKeys, in store: ReelStore) async throws {
    guard let service = try await service(store) else { return }
    _ = try await service.connect(keys)
    await refresh(in: store)
  }

  func disconnect(in store: ReelStore) async throws {
    try await service(store)?.disconnect()
    await refresh(in: store)
  }
}
