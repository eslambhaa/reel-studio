import Foundation
import Observation
import ReelStudioCore

/// The replies: the words, what they say, and whether the customer's service is doing its work.
@MainActor @Observable
final class Replies {
  enum Stop: CaseIterable {
    /// Instagram no longer takes the key.
    case expired
    /// Meta has not allowed the app to read comments or send messages.
    case permission
    /// Instagram's signals arrive, but the app's secret does not fit them.
    case wrongSecret
    /// The service cannot reach Instagram.
    case instagram
    /// It has not looked for comments for a while.
    case silent
    /// It answers, but with older words than the ones on screen.
    case notUpdated
    /// It answers with an error of its own.
    case broken
    /// It was installed again from another Mac, or removed.
    case notOurs
    /// The Keychain does not give us the service's keys.
    case keys
  }
  enum State: Equatable {
    case loading, notInstalled, notConnected
    case working(ReplyStatus)
    /// It looks for comments, but Instagram has never told it anything, so pressing the button would do nothing.
    /// `isSubscribed`: whether Instagram agreed to tell it when it was connected.
    case unconfirmed(isSubscribed: Bool)
    case stopped(Stop)
    /// This Mac cannot ask it now. The replies do not need this Mac. `isBehind`: a change here has not reached it.
    case unknown(isBehind: Bool)

    /// For a report: short, and without the account's name.
    var name: String {
      switch self {
      case .working: "working"
      case .stopped(let why): "stopped \(why)"
      default: "\(self)"
      }
    }

    /// Connected and answering.
    var isConnected: Bool {
      switch self {
      case .working, .unconfirmed: true
      default: false
      }
    }
  }

  private(set) var state = State.loading
  private(set) var rules: [ReplyRule] = []
  private(set) var texts = ReplyTexts()
  private(set) var auto = AutoReplies()
  /// Off: the file goes to everyone, whatever was chosen for each reel.
  private(set) var asksToFollow = true
  /// Newest first.
  private(set) var log: [ReplyLogEntry] = []
  /// Rules the service does not have: it would not take the word or the link.
  private(set) var refused: Set<UUID> = []
  /// What the user gives Meta: two addresses and a word. nil before installing.
  private(set) var forMeta: (webhook: String, privacy: String, connected: String, word: String)?
  /// The customer's apps at Meta, as the service knows them.
  private(set) var apps: [Platform: String] = [:]
  private(set) var instagramApp: String?
  /// The signals are set up once for the service on an app: another of either has to be done again.
  var signalsKey: String { "\(forMeta?.connected ?? "") \(instagramApp ?? "")" }
  /// This app came with a newer service than the one installed.
  private(set) var hasNewerService = false
  /// Something saved here has not reached it.
  private(set) var isBehind = false
  /// An old one takes a rule it does not know, and says nothing.
  private(set) var serviceVersion = Int.max
  enum YouTubeState: Equatable {
    case off, needsService, needsSignIn, on, quota, offline, refused
  }
  private(set) var youTube = YouTubeState.off
  enum FacebookState: Equatable {
    case off, needsService, needsInstagram, needsPage, needsPermission, needsMessages, expired, offline
    /// Facebook never told the service anything, so no button would work.
    case unheard
    case on
  }
  private(set) var facebook = FacebookState.off

  /// Typed and not saved. Here and not in the page, so closing the window loses nothing.
  var typed: ReplyTexts?
  /// The answers to other comments, a line each.
  var typedAuto: String?
  var form: RuleForm?
  /// Nothing on its page can be changed meanwhile, or it would be lost when the page closes.
  private(set) var isSavingForm = false
  /// The Cloudflare key is in the Keychain, because the user asked for it. Written apart, so that asking does not open the
  /// Keychain.
  private(set) var keepsCloudflareKey = false
  private static let keepsKey = "keepsCloudflareKey"
  /// Pasted and not used yet. In memory only, and here for the same reason: the page they are on changes by itself.
  var typedCloudflareKey = ""

  static let logOnScreen = 100
  /// The service looks every five minutes.
  static let silence: TimeInterval = 30 * 60

  @ObservationIgnored private let secrets: SecretStore
  @ObservationIgnored private let http: HTTP
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let script: @Sendable () -> Data?
  @ObservationIgnored private let pause: @Sendable () async throws -> Void
  @ObservationIgnored private var last: Task<Void, Never>?
  @ObservationIgnored private lazy var bundledVersion = script().flatMap(Self.version)

  init(
    secrets: SecretStore = SecretStore(), http: @escaping HTTP = Web.http, defaults: UserDefaults = .standard,
    script: @escaping @Sendable () -> Data? = { Replies.bundledScript },
    pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(4)) }
  ) {
    (self.secrets, self.http, self.script, self.pause) = (secrets, http, script, pause)
    self.defaults = defaults
    keepsCloudflareKey = defaults.bool(forKey: Self.keepsKey)
  }

  nonisolated static var bundledScript: Data? {
    Bundle.main.url(forResource: "worker", withExtension: "js").flatMap { try? Data(contentsOf: $0) }
  }

  nonisolated static func version(of script: Data) -> Int? {
    String(decoding: script, as: UTF8.self).firstMatch(of: /const VERSION = (\d+);/).flatMap { Int($0.1) }
  }

  // MARK: Keeping up

  /// What talks to the service goes one at a time, in order, so an older answer never lands on a newer one.
  private func inTurn<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
    let previous = last
    let task = Task {
      await previous?.value
      return try await work()
    }
    last = Task { _ = await task.result }
    return try await task.value
  }

  func refresh(in store: ReelStore, now: Date = .now) async {
    try? await inTurn { self.state = await self.check(store, now: now) }
  }

  /// Until everything asked so far is done.
  func settle() async { await last?.value }

  private func read(_ store: ReelStore) async throws {
    rules = try await store.replyRules()
    texts = try await store.setting(.replyTexts, as: ReplyTexts.self) ?? ReplyTexts()
    auto = try await store.setting(.autoReplies, as: AutoReplies.self) ?? AutoReplies()
    asksToFollow = try await store.setting(.asksToFollow, as: Bool.self) ?? true
    log = try await store.replyLog(limit: Self.logOnScreen)
  }

  /// nil: not installed.
  func service(_ store: ReelStore) async throws -> ReplyService? {
    guard let url = try await store.setting(.serviceAddress, as: URL.self) else { return nil }
    guard let keys = try keys() else { throw SecretError(status: errSecItemNotFound) }
    let address = url.absoluteString
    forMeta = ("\(address)/webhook", "\(address)/privacy", "\(address)/connected", keys.verify)
    return ReplyService(url: url, syncKey: keys.sync, http: http)
  }

  /// nil: none, or nothing that can be used.
  private func keys() throws -> ServiceKeys? {
    try secrets.get(.replySync).flatMap { try? JSONDecoder().decode(ServiceKeys.self, from: Data($0.utf8)) }
  }

  private func check(_ store: ReelStore, now: Date) async -> State {
    // Without our own words, "none" would be sent and every reply would stop.
    do { try await read(store) } catch { return state == .loading ? .stopped(.notUpdated) : state }
    let wanted = RulesPayload(texts: texts, auto: auto, rules: rules, asksToFollow: asksToFollow)
    var sent = try? await store.setting(.sentRules, as: SentRules.self)
    isBehind = wanted != sent?.rules
    do {
      guard let service = try await service(store) else {
        isBehind = false  // there is nowhere to send it
        youTube = Extra.youTube.isOn(defaults) ? .needsService : .off
        facebook = Extra.facebook.isOn(defaults) ? .needsService : .off
        return .notInstalled
      }
      let status = try await service.status()
      hasNewerService = status.version < bundledVersion ?? 0
      serviceVersion = status.version
      (apps, instagramApp) = (status.apps, status.instagramApp)
      if let now = try? await youTube(status, service) { youTube = now }  // else as it was, and again in a minute
      if let now = try? await facebook(status, service) { facebook = now }
      try await store.know(status.accounts)
      if wanted != sent?.rules || status.reels != wanted.reels.count - (sent?.refused.count ?? 0) {
        do {
          let new = SentRules(rules: wanted, refused: try await service.push(wanted))
          try await store.set(new, for: .sentRules)
          (sent, isBehind) = (new, false)
        } catch let error as ServiceError where error != .offline {
          (sent, isBehind) = (nil, true)  // said below, after the log
        }
      }
      let known = Set(wanted.reels.map(\.id)).subtracting(sent?.refused ?? [])
      refused = sent == nil ? [] : Set(rules.map(\.id)).subtracting(known)
      try await copyLog(from: service, to: store)
      guard status.isConnected else { return .notConnected }
      return sent == nil ? .stopped(.notUpdated) : Self.state(status, now: now)
    } catch let error as ServiceError {
      switch error {
      case .offline: return .unknown(isBehind: wanted != sent?.rules)
      case .broken: return .stopped(.broken)
      default: return .stopped(.notOurs)
      }
    } catch is SecretError {
      return .stopped(.keys)
    } catch { return .stopped(.notUpdated) }
  }

  private func facebook(_ status: ReplyStatus, _ service: ReplyService) async throws -> FacebookState {
    guard Extra.facebook.isOn(defaults) else {
      if status.pageReplies != nil { try await service.stopOnPage() }
      return .off
    }
    guard status.version >= 11 else { return .needsService }
    // The app the page's signals come from is known by Instagram's keys.
    guard status.isPageSigned else { return .needsInstagram }
    guard status.facebook != nil else { return .needsPage }
    guard let page = status.pageReplies else {
      do { try await service.answerOnPage() } catch {
        switch error {
        case .refused("permission"), .refused("refused"): return .needsPermission
        case .refused("expired"): return .expired
        default: return .offline
        }
      }
      return .unheard
    }
    return switch page.problem {
    case "permission": .needsPermission
    case "messages": .needsMessages
    case "expired": .expired
    case "unreachable": .offline
    default: page.heard == nil ? .unheard : .on
    }
  }

  /// The service has the channel's key exactly while the user wants it to answer there.
  private func youTube(_ status: ReplyStatus, _ service: ReplyService) async throws -> YouTubeState {
    guard Extra.youTube.isOn(defaults) else {
      if status.youTube != nil { try await service.disconnectYouTube() }
      return .off
    }
    guard status.version >= 8 else { return .needsService }
    guard let keys = try youTubeKeys(), keys.canReply else {
      if status.youTube != nil { try await service.disconnectYouTube() }
      return .needsSignIn
    }
    guard status.youTube?.key == keys.fingerprint else {
      try await service.connectYouTube(keys)
      return .on
    }
    return switch status.youTube?.state {
    case "expired": .needsSignIn
    case "quota": .quota
    case "offline": .offline
    case "refused": .refused
    default: .on
    }
  }

  private static func state(_ status: ReplyStatus, now: Date) -> State {
    switch status.problem {
    case .expired: return .stopped(.expired)
    case .permission: return .stopped(.permission)
    case .unreachable: return .stopped(.instagram)
    case nil: break
    }
    if let seen = status.lastCheck ?? status.connectedAt, now.timeIntervalSince(seen) > silence {
      return .stopped(.silent)
    }
    if status.lastEvent == nil { return status.badSignature == nil ? .unconfirmed(isSubscribed: status.isSubscribed) : .stopped(.wrongSecret) }
    return .working(status)
  }

  private func copyLog(from service: ReplyService, to store: ReelStore) async throws {
    try await store.forgetOldPeople(at: .now)
    var from = try await store.lastReplyNumber()
    for _ in 0..<5 {  // the rest in a minute
      let page = try await service.log(after: from)
      guard page.last > from else { break }
      try await store.add(page.entries)
      from = page.last
    }
    log = try await store.replyLog(limit: Self.logOnScreen)
  }

  // MARK: What the user changes. Saved here at once; the service hears about it right after.

  private func changed(_ store: ReelStore) async throws {
    try await read(store)
    Task { await refresh(in: store) }
    await Task.yield()  // so `settle` waits for it
  }

  func turn(_ isOn: Bool, _ rules: [ReplyRule], in store: ReelStore) async throws {
    for rule in rules { try await store.setReplies(isOn, for: rule.id) }
    try await changed(store)
  }

  func save(_ rule: ReplyRule, in store: ReelStore) async throws {
    try await store.save(rule)
    try await changed(store)
  }

  func save(_ form: RuleForm, in store: ReelStore) async throws {
    try await read(store)
    guard let rules = form.rules(over: rules) else { throw StoreError.changed }
    for rule in rules { try await store.save(rule) }
    try await changed(store)
  }

  /// The page of one reply: its texts and its words, and then it closes.
  func saveOpenForm(in store: ReelStore) async throws {
    guard let form, !isSavingForm else { return }
    isSavingForm = true
    defer { isSavingForm = false }
    if let typed { try await save(typed, in: store) }
    if form.isNew || form.isChanged { try await save(form, in: store) }
    if self.form?.id == form.id { self.form = nil }  // else another was opened meanwhile
  }

  /// Older posts only. A reel's word goes from its own page.
  func remove(_ rules: [ReplyRule], in store: ReelStore) async throws {
    for rule in rules { try await store.deleteOldPost(rule.id) }
    try await changed(store)
  }

  func save(_ texts: ReplyTexts, in store: ReelStore) async throws {
    guard texts.problems.isEmpty else { throw StoreError.changed }
    try await store.set(texts, for: .replyTexts)
    if typed == texts { typed = nil }  // else more was typed while it was saved
    try await changed(store)
  }

  func askToFollow(_ isOn: Bool, in store: ReelStore) async throws {
    try await store.set(isOn, for: .asksToFollow)
    try await changed(store)
  }

  var hasTyped: Bool { typed != nil || typedAuto != nil }

  var writtenAuto: AutoReplies {
    var auto = auto
    if let typedAuto { auto.commentReplies = typedAuto.components(separatedBy: "\n") }
    return auto
  }

  /// Why what is typed cannot be saved as it is.
  var typedProblem: String? {
    if let problem = typed?.problems.first { return problem.text }
    return typedAuto != nil && !writtenAuto.isGood ? Failure.badAutoReplies : nil
  }

  /// All of it, or nothing when a part is wrong.
  func saveTyped(in store: ReelStore) async throws {
    guard typedProblem == nil else { throw StoreError.changed }
    if let typed { try await save(typed, in: store) }
    if typedAuto != nil { try await saveTypedAuto(in: store) }
  }

  func saveTypedAuto(in store: ReelStore) async throws {
    let sent = typedAuto
    try await read(store)  // the whole of it is written, and a switch may have just been turned
    try await save(writtenAuto, in: store)
    if typedAuto == sent { typedAuto = nil }  // else more was typed while it was saved
  }

  func save(_ auto: AutoReplies, in store: ReelStore) async throws {
    guard auto.isGood else { throw StoreError.changed }
    try await store.set(auto, for: .autoReplies)
    try await changed(store)
  }

  /// Everywhere, or not at all: the service first, because it is the one that can refuse.
  func forget(_ username: String, in store: ReelStore) async throws {
    try await inTurn {
      guard let service = try await self.service(store) else { return }
      try await self.copyLog(from: service, to: store)  // or it would bring the person back
      try await service.forget(username)
      try await store.forgetPerson(username)
      try await self.read(store)
    }
  }

  /// The account's newest posts, for choosing one to answer on.
  func posts(in store: ReelStore) async throws -> [AccountPost] { try await service(store)?.posts() ?? [] }

  /// The same from the Facebook page.
  func pagePosts(in store: ReelStore) async throws -> [AccountPost] { try await service(store)?.pagePosts() ?? [] }

  /// The same from the user's YouTube channel: its newest public videos.
  func videos() async throws -> [AccountPost] {
    guard let keys = try youTubeKeys() else { throw YouTubeError.expired }
    return try await YouTube(keys, http: http).numbers(at: .now).media.map { AccountPost(id: $0.id, caption: $0.caption, permalink: $0.permalink) }
  }

  private func youTubeKeys() throws -> YouTubeKeys? {
    try secrets.get(.youtube).flatMap { try? JSONDecoder().decode(YouTubeKeys.self, from: Data($0.utf8)) }
  }

  // MARK: Setting up

  /// Again with the key that was kept, for a newer version of the service.
  func update(in store: ReelStore) async throws {
    guard let key = try secrets.get(.cloudflare) else {
      try forgetCloudflareKey()
      throw InstallError.badKey
    }
    do { try await install(key: key, in: store) } catch InstallError.badKey {
      try forgetCloudflareKey()  // it was deleted at Cloudflare, or its time ended
      throw InstallError.badKey
    }
  }

  func forgetCloudflareKey() throws {
    try secrets.remove(.cloudflare)
    defaults.removeObject(forKey: Self.keepsKey)
    keepsCloudflareKey = false
  }

  /// The user's Cloudflare key is used here, and kept only when they ask for it, once it has worked.
  func install(key: String, keeping: Bool = false, in store: ReelStore) async throws {
    guard let script = script() else { throw InstallError.refused("worker.js") }
    let keys: ServiceKeys
    if let old = try self.keys() {
      keys = old
    } else {
      keys = ServiceKeys()
      // Before anything is installed with them: a service whose keys are lost has to be connected again.
      try secrets.set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .replySync)
    }
    let old = try await store.setting(.serviceAddress, as: URL.self)
    let url = try await Cloudflare(token: key, http: http, pause: pause).install(script: script, keys: keys)
    if let old, old != url { try await retire(old, keys, in: store) }
    try await inTurn {
      try await store.set(url, for: .serviceAddress)
      // It may be a new one, which knows nothing and counts from one.
      try await store.set(SentRules?.none, for: .sentRules)
      try await store.forgetReplyLog()
    }
    if keeping {
      try secrets.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: .cloudflare)
      defaults.set(true, forKey: Self.keepsKey)
      keepsCloudflareKey = true
    }
    await refresh(in: store)
  }

  /// The service moved to another Cloudflare account. The one left behind would go on answering, and publish what the
  /// user has changed since.
  private func retire(_ url: URL, _ keys: ServiceKeys, in store: ReelStore) async throws {
    let service = ReplyService(url: url, syncKey: keys.sync, http: http)
    var taken: [UUID] = []
    do {
      let (name, orders) = try await service.orders()
      try await store.absorb(orders, from: name, at: .now)
      for post in try await store.posts() where post.isHandedOver && post.platform.isPublishedByService {
        try await service.cancel(post.id, attempt: post.attempt)
        taken.append(post.id)
      }
      try await service.disconnectYouTube()
      try await service.disconnectFacebook()
      try await service.disconnect()
      try await service.forgetLogins()
    } catch ServiceError.missing {
      try await store.loseService(at: .now)  // deleted: nothing more goes out from there
    } catch {
      try await store.approveAgain(taken, at: .now)
      throw InstallError.oldServiceStillOn
    }
    try await store.approveAgain(taken, at: .now)
    try await store.forgetUploads()
    try await store.set(String?.none, for: .serviceStore)
  }

  func disconnect(in store: ReelStore) async throws {
    try await inTurn { try await self.service(store)?.disconnect() }
    await refresh(in: store)
  }
}
