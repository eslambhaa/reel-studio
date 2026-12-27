import Foundation
import Observation
import ReelStudioCore

/// The form of a reel that is not saved yet.
@MainActor @Observable
final class NewReel {
  var draft: ReelDraft
  var linkText = ""
  private(set) var video: URL?
  private(set) var info: VideoInfo?
  private(set) var failure: String?
  private(set) var isSaving = false
  /// Reading a video that was just picked. A large one takes a while.
  private(set) var isChoosing = false
  /// The idea it started from. It names the reel, and is done once the reel is saved.
  private(set) var idea: Idea?
  @ObservationIgnored private var choice = 0

  init(from idea: Idea? = nil, defaults: UserDefaults = .standard) {
    self.idea = idea
    func isOn(_ key: String, at first: Bool) -> Bool { defaults.object(forKey: "newReel.\(key)") as? Bool ?? first }
    draft = ReelDraft(
      reel: Reel(title: idea?.title ?? "", videoPath: "", followersOnly: isOn("followersOnly", at: true)),
      platforms: Set(Platform.allCases.filter { isOn($0.rawValue, at: $0.isOnAtFirst) }))
  }

  var isUntouched: Bool {
    video == nil && linkText.isEmpty && (draft.reel.replyKeyword ?? "").isEmpty && draft.scheduledAt == nil
  }

  /// `file` may be the user's own file or one that `MediaStore.stage` copied from a drop.
  func choose(_ file: URL, in media: MediaStore) async {
    choice += 1
    let mine = choice
    isChoosing = true
    defer { if mine == choice { isChoosing = false } }
    do {
      let info = try await MediaStore.info(of: file)
      guard mine == choice else { return media.unstage(file) }  // another file was picked meanwhile
      if let video { media.unstage(video) }
      (video, self.info, failure) = (file, info, nil)
      draft.reel.title = idea?.title ?? file.deletingPathExtension().lastPathComponent
    } catch {
      media.unstage(file)
      if mine == choice { failure = Failure.text(error) }
    }
  }

  func fail(_ error: any Error) { failure = Failure.text(error) }

  /// All or nothing: the reel is in the database with its own copy of the video, or everything stays as typed.
  func save(in library: Library, at now: Date) async -> UUID? {
    guard let video, !isSaving, !isChoosing else { return nil }
    let link = ReplyLink.parse(linkText)
    guard link != nil || linkText.allSatisfy(\.isWhitespace) else {
      failure = Failure.badLink
      return nil
    }
    isSaving = true
    defer { isSaving = false }
    failure = nil
    let (id, draft) = (draft.reel.id, draft)  // as it was when the button was pressed
    do {
      let path = try await library.media.addVideo(video, to: id)
      let keyword = draft.reel.replyKeyword?.trimmingCharacters(in: .whitespacesAndNewlines)
      let reel = Reel(
        id: id, title: draft.reel.title, videoPath: path, caption: draft.reel.caption,
        replyKeyword: keyword?.isEmpty == false ? keyword : nil, replyLink: link,
        followersOnly: draft.reel.followersOnly, createdAt: now)
      do {
        _ = try await library.store.save(
          ReelDraft(reel: reel, platforms: draft.platforms, scheduledAt: draft.scheduledAt), at: now)
      } catch {
        library.media.undoAdding(id)
        throw error
      }
      library.media.keep(id)
      if var idea {
        idea.isDone = true
        try? await library.store.save(idea)
      }
      library.media.unstage(video)
      return id
    } catch {
      failure = Failure.text(error)
      return nil
    }
  }
}

/// What went wrong, and what to do about it.
enum Failure {
  static let badLink = "الرابط ده مش مظبوط. افتح الملف في المتصفح وانسخ الرابط من فوق."

  static func text(_ error: any Error) -> String {
    switch error {
    case MediaError.notAVideo: "مش قادرين نفتح الفيديو ده. جرّب فيديو MP4 أو MOV، واتأكد إنه لسه في مكانه."
    case MediaError.notAnImage: "مش قادرين نفتح الصورة دي. جرّب صورة JPG أو PNG."
    case MediaError.badShape: "إنستجرام بيقبل الصور من مقاس 4:5 بالطول لحد 1.91:1 بالعرض. قص الصورة دي وضيفها تاني."
    case MediaError.noSpace: "مفيش مساحة كفاية على الجهاز. فضّي مساحة وجرّب تاني."
    case StoreError.changed: "الريل اتغير. راجعه تاني قبل ما توافق."
    case StoreError.timePassed: "الميعاد ده عدّى. اختار ميعاد جديد."
    case StoreError.noPlatform: "اختار منصة واحدة على الأقل."
    case StoreError.notEditable: "الريل ده بدأ ينزل، فمش هينفع يتغير."
    default: "الحفظ مانفعش. اللي كتبته لسه هنا، جرّب تاني."
    }
  }
}
