import Foundation
import Observation
import ReelStudioCore

/// One saved reel, open for review. Everything typed is saved at once; approval takes what is on screen.
@MainActor @Observable
final class ReelEditor {
  var draft: ReelDraft {
    didSet {
      guard draft != oldValue, !isShowing else { return }
      if isLocked || isFrozen { return show(entry) }  // nothing changes an approved reel but `unlock`
      save()
    }
  }
  /// As typed. Only a whole link, or an empty field, reaches the reel.
  var linkText: String {
    didSet {
      guard linkText != oldValue, !isShowing else { return }
      if isLocked || isFrozen { return show(entry) }
      if let link = ReplyLink.parse(linkText) {
        var draft = draft
        if hasSite, draft.reel.replyLink == nil, !draft.hasKeyword { draft.reel.answers = .any }
        draft.reel.replyLink = link
        self.draft = draft
      } else if linkIsEmpty {
        var draft = draft
        if hasSite { draft.reel.answers = .word }  // nothing to answer with
        draft.reel.replyLink = nil
        self.draft = draft
      }
    }
  }
  /// As stored after the last save.
  private(set) var entry: ReelEntry
  private(set) var video: VideoInfo?
  private(set) var videoIsLoaded = false
  private(set) var failure: String?
  private(set) var isWorking = false

  let library: Library
  /// The owner's page is set on this Mac. See `Site`.
  private let hasSite: Bool
  /// Takes an approved reel back from the service, only to change it or for good. Nothing here changes before it returns.
  private let recall: (ReelEntry, _ forEditing: Bool) async throws -> Void
  @ObservationIgnored private var saving: Task<Bool, Never>?
  @ObservationIgnored private var isShowing = false
  @ObservationIgnored private var isDeleted = false
  /// From the press of a button to its result: what is typed in between would not be what was approved.
  @ObservationIgnored private var isFrozen = false

  init(_ entry: ReelEntry, in library: Library, hasSite: Bool = false, recall: @escaping (ReelEntry, _ forEditing: Bool) async throws -> Void = { _, _ in }) {
    (self.entry, self.library, self.hasSite, self.recall) = (entry, library, hasSite, recall)
    draft = entry.draft
    linkText = entry.reel.replyLink?.absoluteString ?? ""
  }

  private var linkIsEmpty: Bool { linkText.allSatisfy(\.isWhitespace) }
  var linkIsBad: Bool { !linkIsEmpty && ReplyLink.parse(linkText) == nil }

  private static let goneOut: [PostStatus] = [.publishing, .published, .unknown]
  var isLocked: Bool { entry.posts.contains { $0.status == .scheduled || Self.goneOut.contains($0.status) } }
  var canUnlock: Bool { isLocked && !entry.posts.contains { Self.goneOut.contains($0.status) } }

  func problems(at now: Date) -> [ReelProblem] { draft.problems(video: video, now: now) }

  func canApprove(at now: Date) -> Bool {
    !isLocked && !linkIsBad && !isWorking && !problems(at: now).contains(where: \.blocks)
  }

  var videoURL: URL? { library.media.url(entry.reel.videoPath) }

  func loadVideo() async {
    video = if let videoURL { try? await MediaStore.info(of: videoURL) } else { nil }
    videoIsLoaded = true
  }

  // MARK: Saving

  /// One save at a time, always of the newest text, until nothing is left.
  private func save() {
    guard saving == nil, !isDeleted else { return }
    saving = Task {
      defer { saving = nil }
      while !isDeleted, draft != saved {
        let sent = draft
        do {
          entry = try await library.store.save(cleaned(sent), at: .now)
          saved = sent
          failure = nil
        } catch {
          failure = Failure.text(error)
          return false
        }
      }
      return true
    }
  }

  /// The draft behind `entry`. It may differ in spaces that saving removes, so typing them does not save forever.
  @ObservationIgnored private lazy var saved = entry.draft

  private func cleaned(_ draft: ReelDraft) -> ReelDraft {
    var draft = draft
    let keyword = draft.reel.replyKeyword?.trimmingCharacters(in: .whitespacesAndNewlines)
    draft.reel.replyKeyword = keyword?.isEmpty == false ? keyword : nil
    if draft.reel.firstComment?.allSatisfy(\.isWhitespace) == true { draft.reel.firstComment = nil }
    return draft
  }

  /// false: the last text is not stored. It is still on screen.
  func finishSaving() async -> Bool {
    if let saving, await !saving.value { return false }
    guard !isDeleted, draft != saved else { return true }
    save()
    return await saving?.value ?? true
  }

  /// Before leaving the page: also waits for a cover that is still being prepared.
  func finish() async -> Bool {
    while isWorking { try? await Task.sleep(for: .milliseconds(20)) }
    return await finishSaving()
  }

  /// Puts the stored reel on screen, over whatever was there.
  private func show(_ entry: ReelEntry) {
    isShowing = true
    defer { isShowing = false }
    self.entry = entry
    draft = entry.draft
    saved = entry.draft
    linkText = entry.reel.replyLink?.absoluteString ?? ""
  }

  /// The clock may have moved the reel on, for example to "missed". Never over unsaved text.
  func refresh() async {
    let before = entry
    guard let read = try? await library.store.library(at: .now),
      let stored = ReelEntry.group(read.reels, read.posts).first(where: { $0.id == entry.id }),
      stored != entry, entry == before, draft == saved, saving == nil, !isWorking, !linkIsBad
    else { return }
    show(stored)
  }

  // MARK: Actions

  /// Everything is right but the time, which is now.
  func canPublishNow(at now: Date) -> Bool {
    !isLocked && !linkIsBad && !isWorking
      && !problems(at: now).contains { $0.blocks && $0 != .noTime && $0 != .timePassed }
  }

  func approve(at now: Date, immediately: Bool = false) async {
    guard immediately ? canPublishNow(at: now) : canApprove(at: now) else { return }
    await work {
      let (seen, seenLink) = (draft, linkText)
      guard await finishSaving() else { return }
      // Text that came in during the save was never checked, or seen beside the button.
      guard draft == seen, linkText == seenLink else {
        failure = Failure.text(StoreError.changed)
        return
      }
      guard await filesAreThere() else { return }
      isFrozen = true
      defer { isFrozen = false }
      show(try await immediately ? library.store.approveNow(entry, at: now) : library.store.approve(entry, at: now))
    }
  }

  private func filesAreThere() async -> Bool {
    func isThere(_ path: String) -> Bool {
      library.media.url(path).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }
    if let cover = entry.reel.coverPath, !isThere(cover) {
      failure = "الغلاف مش موجود. اختاره تاني."
      return false
    }
    if entry.reel.isCarousel {
      if entry.reel.slides.allSatisfy(isThere) { return true }
      failure = "فيه صورة من الكاروسيل مش موجودة. امسحه وضيفه تاني."
      return false
    }
    if !isThere(entry.reel.videoPath) {
      await loadVideo()  // shows the missing video among the problems
      return false
    }
    return true
  }

  func unlock(at now: Date) async {
    guard canUnlock else { return }
    await work {
      isFrozen = true
      defer { isFrozen = false }
      try await recall(entry, true)
      show(try await library.store.cancelApproval(entry.id, at: now))
    }
  }

  func chooseCover(_ image: URL) async {
    guard !isLocked else { return }
    await work {
      let old = draft.reel.coverPath
      let path = try await library.media.setCover(image, of: entry.id)
      draft.reel.coverPath = path
      if await finishSaving() {
        if let old { library.media.removeCover(old, of: entry.id) }
      } else {
        draft.reel.coverPath = old
        library.media.removeCover(path, of: entry.id)
      }
    }
  }

  /// The files go to the Trash after the reel is gone from the database.
  /// `isOut`: the user knows that it is out, and that what is on the platforms stays there.
  func delete(isOut: Bool = false, discardFiles: ((UUID) throws -> Void)? = nil) async -> Bool {
    await work {
      _ = await saving?.value
      isFrozen = true
      defer { isFrozen = false }
      // Also one that was only opened again: its video may still be at the service.
      if !isOut, entry.posts.contains(where: { [.scheduled, .awaitingApproval].contains($0.status) }) { try await recall(entry, false) }
      if isOut { try await library.store.forget(entry.id) } else { try await library.store.delete(entry.id) }
      isDeleted = true
      try? (discardFiles ?? library.media.remove)(entry.id)
    }
    return isDeleted
  }

  private func work(_ action: () async throws -> Void) async {
    guard !isWorking else { return }
    isWorking = true
    defer { isWorking = false }
    failure = nil
    do { try await action() } catch {
      let text = Failure.publishing(error)
      // Someone else changed the reel: show how it is now, so the next approval is of what is on screen.
      if error is StoreError, let read = try? await library.store.library(at: .now),
        let now = ReelEntry.group(read.reels, read.posts).first(where: { $0.id == entry.id })
      {
        show(now)
      }
      failure = text
    }
  }
}
