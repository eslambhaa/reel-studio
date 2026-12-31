import Foundation
import Observation
import ReelStudioCore

/// Many videos at once: each is a new reel of its own, and what they share is written once.
@MainActor @Observable
final class BatchForm {
  /// In the order they go out.
  private(set) var items: [NewReel] = []
  var shared: ReelDraft
  var linkText: String
  let site: Site?
  var start: Date? { didSet { kept = [:] } }
  var everyDays = 1 { didSet { kept = [:] } }
  /// The times of those that could not be saved. The ones before them are taken.
  private var kept: [ObjectIdentifier: Date] = [:]
  /// How many were past the most.
  private(set) var extra = 0
  private(set) var isAdding = false
  private(set) var isSaving = false
  /// Files that are not videos, by name.
  private(set) var refused: [String] = []

  static let most = 30

  var isUntouched: Bool { items.isEmpty }

  init(site: Site? = nil) {
    let first = NewReel(site: site)
    (shared, linkText, self.site) = (first.draft, first.linkText, site)
  }

  func add(_ files: [URL], in media: MediaStore, defaults: UserDefaults = .standard) async {
    guard !isAdding else { return }
    (isAdding, refused, extra) = (true, [], 0)
    defer { isAdding = false }
    // The files in a folder are about one video. Beside many, nobody can say which.
    let folders = Dictionary(grouping: files + items.compactMap(\.video)) { $0.resolvingSymlinksInPath().deletingLastPathComponent() }
    for file in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
      guard items.count < Self.most else {
        extra += 1
        continue
      }
      let item = NewReel(defaults: defaults, readsFolder: folders[file.resolvingSymlinksInPath().deletingLastPathComponent()]?.count == 1)
      await item.choose(file, in: media)
      if item.video == nil { refused.append(file.lastPathComponent) } else { items.append(item) }
    }
  }

  func remove(_ item: NewReel, in media: MediaStore) {
    if let video = item.video { media.unstage(video) }
    items.removeAll { $0 === item }
  }

  func move(_ item: NewReel, by step: Int) {
    guard let from = items.firstIndex(where: { $0 === item }), items.indices.contains(from + step) else { return }
    items.swapAt(from, from + step)
  }

  /// One for each video. Empty until the first is chosen.
  var dates: [Date] {
    guard let start else { return [] }
    // After a save, new ones go on past the times that were given.
    let first = kept.values.max().flatMap { Batch.dates(from: $0, everyDays: everyDays, count: 2).last } ?? start
    let fresh = items.filter { kept[ObjectIdentifier($0)] == nil }
    var next = Batch.dates(from: first, everyDays: everyDays, count: fresh.count).makeIterator()
    return items.compactMap { kept[ObjectIdentifier($0)] ?? next.next() }
  }

  func draft(of item: NewReel, at date: Date?) -> ReelDraft {
    var draft = item.draft
    if !shared.reel.caption.isEmpty { draft.reel.caption = shared.reel.caption }  // else what was beside the video
    draft.reel.replyKeyword = shared.reel.replyKeyword
    draft.reel.replyLink = ReplyLink.parse(linkText)
    draft.reel.followersOnly = shared.reel.followersOnly
    draft.reel.answers = draft.reel.replyLink == nil ? .word : shared.reel.answers
    (draft.platforms, draft.scheduledAt) = (shared.platforms, date)
    return draft
  }

  /// Those that were saved leave the list. One that could not be stays, with its reason, at the time it had.
  func save(in library: Library, at now: Date) async {
    guard !isSaving, !isAdding, dates.count == items.count else { return }
    isSaving = true
    defer { isSaving = false }
    var left: [NewReel] = []
    var times: [ObjectIdentifier: Date] = [:]
    for (item, date) in zip(items, dates) {
      item.draft = draft(of: item, at: date)
      item.linkText = linkText
      if let id = await item.save(in: library, at: now) {
        for post in (try? await library.store.posts()) ?? [] where post.reelID == id {
          _ = try? await library.store.apply(.submit, to: post.id, at: now)
        }
      } else {
        left.append(item)
        times[ObjectIdentifier(item)] = date
      }
    }
    (items, kept) = (left, times)
  }
}
