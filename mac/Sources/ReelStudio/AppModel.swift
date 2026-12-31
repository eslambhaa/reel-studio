import Foundation
import Observation
import ReelStudioCore

enum Screen: Hashable {
  case home, reels, newReel, batch, carousel
  case reel(UUID)
  case replies, stats, accounts, settings, setup

  /// A page on the way to publishing, with a way back.
  var isStep: Bool {
    switch self {
    case .newReel, .batch, .carousel, .reel: true
    default: false
    }
  }

  static let tabs: [Screen] = [.home, .reels, .replies, .stats, .accounts, .settings]

  var tab: Screen {
    switch self {
    case .newReel, .batch, .carousel, .reel: .reels
    case .setup: .accounts
    default: self
    }
  }
}

enum AppProblem: Equatable { case damagedData, newerData, cannotOpen }

/// `uploading`: a reel is on its way, and stops with the app. `unfinishedReel` has no video yet, so it cannot be saved.
enum QuitQuestion { case uploading, unsavedBatch, unsavedReel, unfinishedReel, unsavedReply, saveFailed }
/// `save` also means "try again" when a save has failed.
enum QuitAnswer { case save, discard, cancel }

@MainActor @Observable
final class AppModel {
  private(set) var screen = Screen.home
  /// Where "back" goes from a step.
  private var origin = Screen.reels
  private(set) var entries: [ReelEntry] = []
  private(set) var library: Library?
  private(set) var problem: AppProblem?
  private(set) var isLoaded = false
  /// The last refresh failed. What is on screen stays: it may hold text that is not saved yet.
  private(set) var isStale = false
  /// Items the app could not read. They stay in the file.
  private(set) var unreadable = 0
  /// When the lists were read. "Today" and "tomorrow" on screen are counted from here.
  private(set) var now = Date.now
  /// Kept while the user looks at other pages, until it is saved.
  private(set) var newReel: NewReel
  /// The same for many at once.
  private(set) var batch: BatchForm
  private(set) var carousel: CarouselForm
  let site: Site?
  /// Which side of the reels page is open.
  var reelsWay = ReelsView.Way.list
  let replies: Replies
  let publisher: Publisher
  let licensing: Licensing
  /// Set by a page with something to save. false: the save failed, so stay.
  @ObservationIgnored var leave: (() async -> Bool)?

  @ObservationIgnored private var openEditor: ReelEditor?

  /// Kept while its reel is on screen, even if the window is closed and opened again.
  func editor(for entry: ReelEntry, in library: Library) -> ReelEditor {
    if let openEditor, openEditor.entry.id == entry.id { return openEditor }
    let editor = ReelEditor(entry, in: library, hasSite: site != nil) { [publisher] in try await publisher.recall($0, in: library, forEditing: $1) }
    openEditor = editor
    return editor
  }

  var reels: [Reel] { entries.map(\.reel) }
  var posts: [Post] { entries.flatMap(\.posts) }

  @ObservationIgnored private let open: @Sendable () async throws -> Library
  @ObservationIgnored private var opening: Task<Library, any Error>?
  @ObservationIgnored private let defaults: UserDefaults

  init(
    replies: Replies = Replies(), publisher: Publisher? = nil, licensing: Licensing? = nil, defaults: UserDefaults = .standard,
    site: Site? = nil,
    open: @escaping @Sendable () async throws -> Library
  ) {
    (self.replies, self.open, self.defaults) = (replies, open, defaults)
    self.publisher = publisher ?? Publisher(replies: replies)
    self.licensing = licensing ?? Licensing()
    let site = site ?? Site(defaults: defaults)
    (self.site, newReel, batch, carousel) = (site, NewReel(site: site), BatchForm(site: site), CarouselForm(site: site))
  }

  // MARK: Setup

  private(set) var setup = SetupProgress()
  private(set) var hasReadSetup = false
  private(set) var feed: Feed?
  /// A form the accounts page has to open.
  var wantedForm: Replies.State.Fix?

  /// Where the newest version and the videos are written. Without it the app does not mention either.
  nonisolated static var feedAddress: URL? {
    (Bundle.main.object(forInfoDictionaryKey: "ReelStudioFeed") as? String).flatMap(URL.init(string:))
  }

  /// A newer version than this one, and where it is.
  var update: (version: String, download: URL)? {
    guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
    return feed?.update(from: current, paidUntil: licensing.state == .notNeeded ? nil : licensing.paidUntil ?? .distantPast)
  }

  func readFeed() async {
    guard let address = Self.feedAddress, let new = await Feed.read(address) else { return }
    feed = new
  }

  func confirmAccount() async { await see(.account) }

  /// Looks at what works, and remembers it.
  func noteSetup() async {
    guard let store = library?.store else { return }
    if !hasReadSetup {
      // Not read is not the same as not started: writing now would lose how far they got.
      guard let saved = try? await store.setup() else { return }
      (setup, hasReadSetup) = (saved, true)
    }
    switch replies.state {
    case .loading, .notInstalled, .unknown, .stopped(.notOurs), .stopped(.keys): break
    case .working, .unconfirmed, .stopped(.instagram), .stopped(.silent): await see(.instagram)
    default: await see(.service)
    }
    if replies.log.contains(where: { $0.result == .fileSent }) { await see(.test) }
  }

  private func see(_ step: SetupStep) async {
    var new = setup
    new.see(step)
    guard new != setup else { return }
    setup = new
    try? await library?.store.set(new, for: .setup)
  }

  func report() -> String {
    let info = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let system = ProcessInfo.processInfo.operatingSystemVersion
    return ProblemReport(
      version: info ?? "dev", system: "\(system.majorVersion).\(system.minorVersion)", setup: setup,
      states: [
        ("Service", replies.state.name), ("Waiting reels", "\(publisher.problems.count)"),
        ("Facebook", publisher.facebook.map { "\($0)" } ?? "not asked"),
      ], entries: entries, replies: replies.log, now: .now
    ).text
  }

  // MARK: Numbers

  private(set) var numbers = AccountNumbers()
  private(set) var filesSent: [Date] = []
  /// When reels do best here. Worked out when the numbers change, not on every drawing.
  private(set) var bestTime = BestTime(AccountNumbers(), now: .now)
  private(set) var home: HomeNumbers?
  /// The talk about the numbers. Kept until the app closes, and nowhere else.
  var talk: [CaptionWriter.Line] = []
  /// Kept here, so opening another form does not lose it.
  let youTubeSignIn = YouTubeSignIn()
  let metaLogin = MetaLogin()
  private(set) var ideas: [Idea] = []
  /// What the replies did in the longest period, for the way from a comment to the file.
  private(set) var recentReplies: [ReplyLogEntry] = []
  /// Why there are no views, when waiting will not bring them.
  /// The page's history needs one more permission.
  private(set) var numbersLackPage = false
  enum NumbersProblem { case permission, oldService }
  private(set) var numbersProblem: NumbersProblem?

  /// Everything that went out or stopped, newest first.
  var history: [(reel: Reel, post: Post, date: Date?)] {
    let ended: [PostStatus] = [.published, .failed, .missed, .unknown]
    return entries.flatMap { entry in
      entry.posts.filter { ended.contains($0.status) }.map { (entry.reel, $0, $0.delivery.publishedAt ?? $0.scheduledAt) }
    }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
  }

  /// From the file on this Mac.
  func loadNumbers() async {
    guard let store = library?.store, let read = try? await store.numbers(at: .now) else { return }
    numbers = read
    bestTime = BestTime(read, now: .now)
    await loadReplies()
    filesSent = (try? await store.filesSent(since: Date(timeIntervalSince1970: 0))) ?? []
    let (files, entries, log) = (filesSent, entries, recentReplies)
    home = await Task.detached { HomeNumbers(read, files: files, entries: entries, log: log, now: .now) }.value
  }

  private func loadReplies() async {
    guard let log = try? await library?.store.replyLog(since: .now.addingTimeInterval(-91 * 86400)), log != recentReplies else { return }
    recentReplies = log
  }

  /// Copies what the service has written down since the last time.
  /// false: they did not come.
  @discardableResult func pullNumbers() async -> Bool {
    guard let store = library?.store else { return false }
    await publisher.pullYouTubeNumbers(to: store)
    await loadNumbers()
    guard let service = try? await replies.service(store) else { return true }
    do {
      var since = try await store.lastNumberDay()
      for _ in 0..<20 {
        var page = try await service.numbers(since: since)
        // Both, whatever the first one says.
        let changes = [try await store.startNumbers(for: page.account), try await store.startNumbers(forPage: page.page)]
        if changes.contains(true) {
          since = "2026-01-01"  // all that the service has: some of it went with the old ones
          page = try await service.numbers(since: since)
        }
        try await store.absorb(page)
        numbersProblem = page.refused == true ? .permission : nil
        numbersLackPage = page.pageRefused == true
        guard page.more, let last = page.numbers.last?.day, last > since else { break }
        since = last
      }
    } catch {
      if error as? ServiceError == .missing { numbersProblem = .oldService }
      return false  // again in half an hour
    }
    await loadNumbers()
    return true
  }

  // MARK: The button that brings everything up to date

  private(set) var isRefreshing = false
  /// What came of it, until it is read.
  var news: News?
  /// Typed, or saved here and not at the service yet.
  var hasUnsent: Bool { replies.hasTyped || replies.isBehind }
  /// Replies up to here were already counted for the user. Set when the app opens.
  @ObservationIgnored private var countedUpTo: Int?
  /// Something saved was opened again, and only its own button saves it.
  private var hasOpenForm: Bool {
    (screen == .newReel && newReel.isOpened) || (screen == .carousel && carousel.isOpened) || (screen == .replies && replies.form?.isChanged == true)
  }

  /// Saves what is typed on the page, sends it, and brings what is new. An upload goes on after it.
  func refresh() async {
    guard !isRefreshing, let library else { return }
    (isRefreshing, news) = (true, nil)
    defer { isRefreshing = false }
    let (hadUnsent, isMessage) = (hasUnsent, replies.typed != nil)
    do { try await replies.saveTyped(in: library.store) } catch {
      return news = .notSaved(replies.typedProblem ?? "الحفظ مانفعش. جرّب تاني.")
    }
    if let leave, await !leave() { return news = .notSaved("راجع المكتوب في الصفحة، وبعدها دوس «حدّث» تاني.") }
    if openEditor?.linkIsBad == true { return news = .notSaved(Failure.badLink) }
    await replies.refresh(in: library.store)
    await noteSetup()
    handOver()
    var hasNumbers = true
    if case .unknown = replies.state {} else {  // without a line they would only wait
      await publisher.look(in: library.store)
      hasNumbers = await pullNumbers()
    }
    Task { await readFeed() }
    await load()
    let log = (try? await library.store.replyLog(limit: 5000)) ?? []
    let came = log.filter { $0.id > countedUpTo ?? .max && $0.result != .failed }
    countedUpTo = log.first?.id ?? countedUpTo
    news = isStale ? .stale : .of(
      replies, sent: hadUnsent ? (isMessage ? .message : .other) : nil, came: ReplyVisit.group(came).count,
      missing: [hasNumbers ? nil : "الأرقام ماوصلتش، وهنجيبها لوحدنا.", hasOpenForm ? "اللي مفتوح للتعديل ليه زرار حفظ لوحده." : nil].compactMap(\.self), now: now)
  }

  /// Every minute for as long as the app is open, and right after the Mac wakes: this clock keeps counting during sleep.
  /// Apart from each other, because a slow line must not hold the lists.
  func keepUp() {
    func every(_ time: Duration, _ work: @escaping @MainActor (AppModel) async -> Void) {
      Task {
        while !Task.isCancelled {
          await work(self)
          try? await Task.sleep(for: time, clock: .continuous)
        }
      }
    }
    every(.seconds(60)) { await $0.load() }
    every(.seconds(60)) { model in
      while model.library == nil { try? await Task.sleep(for: .seconds(1)) }
      model.handOver()
    }
    every(.seconds(60)) { model in
      while model.library == nil { try? await Task.sleep(for: .seconds(1)) }
      if let store = model.library?.store { await model.replies.refresh(in: store) }
      await model.loadReplies()
      await model.noteSetup()
    }
    every(.seconds(1800)) { model in
      while model.library == nil { try? await Task.sleep(for: .seconds(1)) }
      await model.loadNumbers()
      await model.pullNumbers()
    }
    every(.seconds(6 * 3600)) { await $0.readFeed() }
  }

  /// Instagram is connected, and nothing has been heard from it yet: its signals are set up at Meta after that.
  var needsSignals: Bool {
    guard case .unconfirmed(let isSubscribed) = replies.state else { return false }
    return !isSubscribed || metaLogin.repliesAsked != replies.signalsKey
  }

  /// The same for the page, where answering is turned on apart.
  var needsPageSignals: Bool { [.unheard, .needsMessages].contains(replies.facebook) }

  /// To where something is put right: the guide until Instagram was connected once, and then the accounts page.
  func open(_ fix: Replies.State.Fix) async {
    if fix == .signals { metaLogin.restartReplies() }  // nothing has come since, so they are gone through again
    if fix == .pageSignals, replies.facebook == .needsMessages { metaLogin.goBack(to: "pageMessages", .pageReplies) }
    // Only while the guide stands at that very step: it never goes back to one that is over.
    let isInGuide =
      switch (fix, setup.current) {
      case (.install, .account?), (.install, .service?), (.connect, .account?), (.connect, .service?), (.connect, .instagram?), (.signals, .test?): true
      default: false
      }
    if hasReadSetup && isInGuide { return await show(.setup) }
    await show(.accounts)
    if screen == .accounts { wantedForm = fix }
  }

  /// Without waiting: it can take many minutes. Each lane is shown as soon as it ends.
  func handOver() {
    guard let library else { return }
    for lane in Publisher.Lane.allCases {
      Task {
        await publisher.step(in: library, [lane])
        // A video that just arrived at YouTube has its number, and the service answers on it from then on, without this Mac.
        if lane == .youTube, let rules = try? await library.store.replyRules(), rules != replies.rules { await replies.refresh(in: library.store) }
        await load()
      }
    }
  }

  // MARK: Stories

  private var storiesDone: Set<UUID> = []
  @ObservationIgnored private var storiesTold: Set<UUID> = []

  /// What went out on Instagram in the last day. Later, a story of it is old news.
  var storiesToShare: [ReelEntry] {
    guard Extra.story.isOn(defaults) else { return [] }
    return entries.filter { entry in
      !storiesDone.contains(entry.id)
        && entry.posts.contains { $0.platform == .instagram && $0.status == .published && $0.delivery.publishedAt.map { now.timeIntervalSince($0) < 86400 } == true }
    }
  }

  func finishStory(_ id: UUID) async {
    storiesDone.insert(id)
    // Those that are too old to be asked about are not kept.
    storiesDone.formIntersection(entries.filter { $0.posts.contains { $0.delivery.publishedAt.map { now.timeIntervalSince($0) < 86400 } == true } }.map(\.id))
    try? await library?.store.set(storiesDone, for: .storiesDone)
  }

  private func remindOfStories() {
    for entry in storiesToShare where storiesTold.insert(entry.id).inserted {
      Notice.tell(entry.id.uuidString, "الريل نزل على إنستجرام", "شارك «\(entry.reel.title)» في الاستوري من موبايلك.")
    }
  }

  func load(at now: Date = .now) async {
    defer { isLoaded = true }
    // Opening the file can upgrade it, and then the older version that the customer paid for could not read it.
    guard licensing.state.isOpen else { return }
    do {
      let library = try await opened()
      let read = try await library.store.library(at: now)
      entries = ReelEntry.group(read.reels, read.posts)
      if countedUpTo == nil { countedUpTo = try? await library.store.lastReplyNumber() }
      unreadable = read.unreadable
      ideas = (try? await library.store.ideas()) ?? ideas
      if let done = try? await library.store.setting(.storiesDone, as: Set<UUID>.self) { storiesDone = done }
      self.now = now
      (problem, isStale) = (nil, false)
      remindOfStories()
      if let site { Task { await site.follow(entries) } }
      if case .reel(let id) = screen, !entries.contains(where: { $0.id == id }) {
        leave = nil
        openEditor = nil
        screen = .reels
      }
    } catch {
      guard library == nil else {
        isStale = true
        return
      }
      problem =
        switch error as? DatabaseError {
        case .damaged: .damagedData
        case .newerVersion: .newerData
        default: .cannotOpen
        }
    }
  }

  /// A locked file can take seconds to open, so not on the main thread. Loads that overlap share one attempt.
  private func opened() async throws -> Library {
    if let library { return library }
    let task = opening ?? Task.detached { [open] in try await open() }
    opening = task
    do {
      let library = try await task.value
      self.library = library
      return library
    } catch {
      opening = nil
      throw error
    }
  }

  func show(_ next: Screen) async {
    guard next != screen else { return }
    if let leave, await !leave() { return }
    guard await closeOpened() else { return }
    if next.isStep {
      // From a form to its review and back again. Any other step was not the page before this one.
      if case .reel = next, [.newReel, .carousel].contains(screen) { origin = screen } else { origin = screen.isStep ? .reels : screen }
    }
    leave = nil
    openEditor = nil
    if next == .newReel && newReel.isUntouched { newReel = NewReel(from: startingIdea, site: site) }  // settings may have changed
    if next == .newReel && publisher.channel == nil { newReel.draft.platforms.remove(.youtube) }
    screen = next
  }

  /// One page back. From the review of what was just written, that is the form with all of it: something was forgotten.
  /// What is approved already is left alone.
  func goBack() async {
    guard case .reel(let id) = screen, [.newReel, .carousel].contains(origin) else { return await show(origin) }
    if await openForm(of: id) { origin = .reels } else { await show(.reels) }
  }

  /// The form of a saved reel, to change anything in it. false: it is approved or out, or another one is being written.
  func openForm(of id: UUID) async -> Bool {
    func saved() -> ReelEntry? {
      entries.first { $0.id == id && !$0.posts.contains { [.scheduled, .publishing, .published, .unknown].contains($0.status) } }
    }
    guard let library, let entry = saved(), entry.reel.isCarousel ? carousel.isUntouched : newReel.isUntouched else { return false }
    if let leave, await !leave() { return false }
    leave = nil
    guard let entry = saved() else { return false }  // with what was typed last
    let files = (entry.reel.isCarousel ? entry.reel.slides : [entry.reel.videoPath]).compactMap(library.media.url)
    guard let first = files.first else { return false }
    if entry.reel.isCarousel {
      carousel = CarouselForm(opening: entry, files: files, site: site)
    } else {
      newReel = NewReel(opening: entry, video: first, site: site)
      await newReel.look()
    }
    await show(entry.reel.isCarousel ? .carousel : .newReel)
    origin = .reel(id)
    return true
  }

  /// A saved reel that was opened in its form again is saved when the user goes elsewhere, as on its own page.
  private func closeOpened() async -> Bool {
    guard let library else { return true }
    if screen == .newReel, newReel.isOpened {
      guard await newReel.save(in: library, at: .now) != nil else { return false }
      newReel = NewReel(site: site)
    } else if screen == .carousel, carousel.isOpened {
      guard await carousel.save(in: library, at: .now) != nil else { return false }
      carousel = CarouselForm(site: site)
    } else {
      return true
    }
    await load()
    return true
  }

  func saveNewReel(thenReview: Bool) async {
    guard let library, let id = await newReel.save(in: library, at: .now) else { return }
    newReel = NewReel(site: site)
    await load()
    if thenReview {
      for post in posts where post.reelID == id { _ = try? await library.store.apply(.submit, to: post.id, at: .now) }
      await load()
    }
    await show(thenReview ? .reel(id) : .reels)
  }

  /// false: another new reel is being written, and it stays.
  func startReel(from idea: Idea) async -> Bool {
    guard newReel.isUntouched else { return false }
    startingIdea = idea
    await show(.newReel)
    startingIdea = nil
    return true
  }
  @ObservationIgnored private var startingIdea: Idea?

  func saveBatch() async {
    guard let library else { return }
    await batch.save(in: library, at: .now)
    await load()
    guard batch.isUntouched else { return }  // what could not be saved stays, with its reason
    batch = BatchForm(site: site)
    reelsWay = .list
    await show(.reels)
  }

  func saveCarousel() async {
    guard let library, let id = await carousel.save(in: library, at: .now) else { return }
    carousel = CarouselForm(site: site)
    await load()
    await show(.reel(id))
  }

  /// Exactly the ones that were shown. Returns those that could not be approved, and why.
  func approveAll(_ seen: [ReelEntry], titles: [UUID: String] = [:]) async -> [String] {
    guard let library else { return [] }
    var left: [String] = []
    for var entry in seen {
      // First, so a reel that is refused below keeps the title that was typed.
      if let title = titles[entry.id], title != entry.reel.title {
        do { entry = try await library.store.rename(entry, to: title) } catch {
          left.append("«\(entry.reel.title)»: \(Failure.text(error))")
          continue
        }
      }
      var info: VideoInfo?
      if let file = library.media.url(entry.reel.videoPath), !entry.reel.isCarousel { info = try? await MediaStore.info(of: file) }
      if !([entry.reel.coverPath].compactMap(\.self) + entry.reel.slides).allSatisfy(library.media.isThere) {
        left.append("«\(entry.reel.title)»: الغلاف أو صورة من الصور مش موجودة.")
        continue
      }
      if let problem = entry.draft.problems(video: info, now: .now).first(where: \.blocks) {
        left.append("«\(entry.reel.title)»: \(problem.text)")
        continue
      }
      do { _ = try await library.store.approve(entry, at: .now) } catch { left.append("«\(entry.reel.title)»: \(Failure.text(error))") }
    }
    await load()
    handOver()
    return left
  }

  /// Nothing the user typed is lost without asking.
  func canQuit(ask: (QuitQuestion) async -> QuitAnswer) async -> Bool {
    if publisher.isUploading, await ask(.uploading) != .discard { return false }
    while let leave, await !leave() {
      switch await ask(.saveFailed) {
      case .save: continue
      case .cancel: return false
      case .discard: self.leave = nil
      }
    }
    if replies.form?.isChanged == true {
      await show(.replies)
      guard await ask(.unsavedReply) == .discard else { return false }
    }
    if !batch.isUntouched || !carousel.isUntouched {
      await show(batch.isUntouched ? .carousel : .batch)
      guard await ask(.unsavedBatch) == .discard else { return false }
    }
    await site?.settle()
    while newReel.isSaving { try? await Task.sleep(for: .milliseconds(20)) }
    if newReel.video == nil && !newReel.isUntouched {
      return await ask(.unfinishedReel) == .discard
    }
    if newReel.video != nil {
      switch await ask(.unsavedReel) {
      case .cancel: return false
      case .discard: break
      case .save:
        guard let library, await newReel.save(in: library, at: .now) != nil else {
          await show(.newReel)  // where the reason is shown
          return false
        }
      }
    }
    return true
  }

  nonisolated static func dataDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) throws
    -> URL
  {
    #if DEBUG
      if environment["REELSTUDIO_DEMO"] == "1" { return Demo.directory }
    #endif
    return try AppInfo.dataDirectory()
  }
}
