import Foundation
import Observation
import ReelStudioCore

/// Many videos at once: each is a new reel of its own, and what they share is written once.
@MainActor @Observable
final class BatchForm {
  /// In the order they go out.
  private(set) var items: [NewReel] = []
  var shared = NewReel().draft
  var linkText = ""
  var start: Date?
  var everyDays = 1
  private(set) var isAdding = false
  private(set) var isSaving = false
  /// Files that are not videos, by name.
  private(set) var refused: [String] = []

  static let most = 30

  var isUntouched: Bool { items.isEmpty }

  func add(_ files: [URL], in media: MediaStore) async {
    guard !isAdding else { return }
    (isAdding, refused) = (true, [])
    defer { isAdding = false }
    for file in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
      guard items.count < Self.most else { break }
      let item = NewReel()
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
  var dates: [Date] { start.map { Batch.dates(from: $0, everyDays: everyDays, count: items.count) } ?? [] }

  func draft(of item: NewReel, at date: Date?) -> ReelDraft {
    var draft = item.draft
    draft.reel.caption = shared.reel.caption
    draft.reel.replyKeyword = shared.reel.replyKeyword
    draft.reel.replyLink = ReplyLink.parse(linkText)
    draft.reel.followersOnly = shared.reel.followersOnly
    (draft.platforms, draft.scheduledAt) = (shared.platforms, date)
    return draft
  }

  /// Those that were saved leave the list. One that could not be stays, with its reason, at the time it had.
  func save(in library: Library, at now: Date) async {
    guard !isSaving, !isAdding, dates.count == items.count else { return }
    isSaving = true
    defer { isSaving = false }
    var left: [NewReel] = []
    for (item, date) in zip(items, dates) {
      item.draft = draft(of: item, at: date)
      item.linkText = linkText
      if let id = await item.save(in: library, at: now) {
        for post in (try? await library.store.posts()) ?? [] where post.reelID == id {
          _ = try? await library.store.apply(.submit, to: post.id, at: now)
        }
      } else {
        left.append(item)
      }
    }
    items = left
  }
}
