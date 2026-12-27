import Foundation
import Observation
import ReelStudioCore

enum Screen: Hashable {
  case home, reels, newReel
  case reel(UUID)
  case replies, stats, settings

  static let tabs: [Screen] = [.home, .reels, .replies, .stats, .settings]

  var tab: Screen {
    switch self {
    case .newReel, .reel: .reels
    default: self
    }
  }
}

enum AppProblem: Equatable { case damagedData, newerData, cannotOpen }

/// `unfinishedReel` has no video yet, so it cannot be saved.
enum QuitQuestion { case unsavedReel, unfinishedReel, saveFailed }
/// `save` also means "try again" when a save has failed.
enum QuitAnswer { case save, discard, cancel }

@MainActor @Observable
final class AppModel {
  private(set) var screen = Screen.home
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
  private(set) var newReel = NewReel()
  let replies: Replies
  let publisher: Publisher
  /// Set by a page with something to save. false: the save failed, so stay.
  @ObservationIgnored var leave: (() async -> Bool)?

  @ObservationIgnored private var openEditor: ReelEditor?

  /// Kept while its reel is on screen, even if the window is closed and opened again.
  func editor(for entry: ReelEntry, in library: Library) -> ReelEditor {
    if let openEditor, openEditor.entry.id == entry.id { return openEditor }
    let editor = ReelEditor(entry, in: library) { [publisher] in try await publisher.recall($0, in: library) }
    openEditor = editor
    return editor
  }

  var reels: [Reel] { entries.map(\.reel) }
  var posts: [Post] { entries.flatMap(\.posts) }

  @ObservationIgnored private let open: @Sendable () async throws -> Library
  @ObservationIgnored private var opening: Task<Library, any Error>?

  init(
    replies: Replies = Replies(), publisher: Publisher? = nil, open: @escaping @Sendable () async throws -> Library
  ) {
    (self.replies, self.open) = (replies, open)
    self.publisher = publisher ?? Publisher(replies: replies)
  }

  // MARK: Numbers

  private(set) var numbers = AccountNumbers()
  private(set) var filesSent: [Date] = []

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
    filesSent = (try? await store.filesSent(since: .now.addingTimeInterval(-181 * 86400))) ?? []
  }

  /// Copies what the service has written down since the last time.
  func pullNumbers() async {
    guard let store = library?.store, let service = try? await replies.service(store) else { return }
    do {
      var since = try await store.lastNumberDay()
      for _ in 0..<20 {
        let page = try await service.numbers(since: since)
        try await store.absorb(page)
        guard page.more, let last = page.numbers.last?.day, last > since else { break }
        since = last
      }
    } catch { return }  // again in half an hour
    await loadNumbers()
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
      guard let library = model.library else { return }
      await model.publisher.step(in: library)
      await model.load()
    }
    every(.seconds(60)) { model in
      while model.library == nil { try? await Task.sleep(for: .seconds(1)) }
      if let store = model.library?.store { await model.replies.refresh(in: store) }
    }
    every(.seconds(1800)) { model in
      while model.library == nil { try? await Task.sleep(for: .seconds(1)) }
      await model.pullNumbers()
    }
  }

  /// Without waiting: it can take many minutes.
  func handOver() {
    guard let library else { return }
    Task {
      await publisher.step(in: library)
      await load()
    }
  }

  func load(at now: Date = .now) async {
    defer { isLoaded = true }
    do {
      let library = try await opened()
      let read = try await library.store.library(at: now)
      entries = ReelEntry.group(read.reels, read.posts)
      unreadable = read.unreadable
      self.now = now
      (problem, isStale) = (nil, false)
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
    leave = nil
    openEditor = nil
    if next == .newReel && newReel.isUntouched { newReel = NewReel() }  // settings may have changed
    screen = next
  }

  func saveNewReel(thenReview: Bool) async {
    guard let library, let id = await newReel.save(in: library, at: .now) else { return }
    newReel = NewReel()
    await load()
    if thenReview {
      for post in posts where post.reelID == id { _ = try? await library.store.apply(.submit, to: post.id, at: .now) }
      await load()
    }
    await show(thenReview ? .reel(id) : .reels)
  }

  /// Nothing the user typed is lost without asking.
  func canQuit(ask: (QuitQuestion) async -> QuitAnswer) async -> Bool {
    while let leave, await !leave() {
      switch await ask(.saveFailed) {
      case .save: continue
      case .cancel: return false
      case .discard: self.leave = nil
      }
    }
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
