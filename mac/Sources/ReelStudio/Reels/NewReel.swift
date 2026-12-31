import Foundation
import Observation
import ReelStudioCore

/// The form of a reel that is not saved yet.
@MainActor @Observable
final class NewReel {
  var draft: ReelDraft
  var linkText = ""
  /// Goes up to the owner's page with the save, and its link takes the place of `linkText`.
  var file: PickedFile?
  private(set) var isUploading = false
  let site: Site?
  private(set) var video: URL?
  private(set) var info: VideoInfo?
  private(set) var failure: String?
  private(set) var isSaving = false
  /// What came from the files beside the video.
  private(set) var found: String?
  @ObservationIgnored private var cover: URL?
  @ObservationIgnored private let readsFolder: Bool
  /// As it came from the files, so that another video does not keep it.
  @ObservationIgnored private var filled = VideoFolder()
  /// Reading a video that was just picked. A large one takes a while.
  private(set) var isChoosing = false
  /// The idea it started from. It names the reel, and is done once the reel is saved.
  private(set) var idea: Idea?
  @ObservationIgnored private var choice = 0
  /// The reel it was opened from again, and that reel's own video.
  @ObservationIgnored private let opened: (reel: Reel, video: URL)?
  var isOpened: Bool { opened != nil }

  init(from idea: Idea? = nil, defaults: UserDefaults = .standard, readsFolder: Bool = true, site: Site? = nil) {
    (self.idea, opened, self.site) = (idea, nil, site)
    self.readsFolder = readsFolder && Extra.folder.isOn(defaults)
    func isOn(_ key: String, at first: Bool) -> Bool { defaults.object(forKey: "newReel.\(key)") as? Bool ?? first }
    draft = ReelDraft(
      reel: Reel(title: idea?.title ?? "", videoPath: "", followersOnly: isOn("followersOnly", at: true)),
      platforms: Set(Platform.allCases.filter { isOn($0.rawValue, at: $0.isOnAtFirst) }))
    if let site { (linkText, draft.reel.answers) = (site.link, .any) }
  }

  /// One that is saved, to change anything in it.
  init(opening entry: ReelEntry, video: URL, site: Site? = nil) {
    (draft, opened, self.video, readsFolder, self.site) = (entry.draft, (entry.reel, video), video, false, site)
    linkText = entry.reel.replyLink?.absoluteString ?? ""
  }

  /// Reads the video of an opened reel.
  func look() async { if let video { info = try? await MediaStore.info(of: video) } }

  var isUntouched: Bool {
    video == nil && file == nil && linkText == (site?.link ?? "") && (draft.reel.replyKeyword ?? "").isEmpty && draft.scheduledAt == nil
  }

  func choose(pdf: URL) async {
    guard !isSaving else { return }
    let title = draft.reel.title
    // Not on the main thread: iCloud may have to bring it first.
    let read = await Task.detached { Result { () throws(SiteProblem) in try PickedFile(pdf, title: title) } }.value
    guard !isSaving else { return }
    switch read {
    case .success(let new): (file, failure) = (file?.replaced(by: new) ?? new, nil)
    case .failure(let problem): failure = problem.text
    }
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
      if !isOpened { draft.reel.title = idea?.title ?? file.deletingPathExtension().lastPathComponent }
      read(VideoFolder(beside: file))
    } catch {
      media.unstage(file)
      if mine == choice { failure = Failure.text(error) }
    }
  }

  /// Only what is still empty is filled. The title is the file's name until then.
  private func read(_ folder: VideoFolder) {
    (found, cover) = (nil, nil)
    guard readsFolder else { return }
    if let old = filled.caption, draft.reel.caption == old { draft.reel.caption = "" }
    if let old = filled.youTubeCaption, draft.reel.captions[.youtube] == old { draft.reel.captions[.youtube] = nil }
    filled = folder
    var names: [String] = []
    if idea == nil, let title = folder.title { draft.reel.title = title; names.append("العنوان") }
    if draft.reel.caption.isEmpty, let caption = folder.caption { draft.reel.caption = caption; names.append("الكابشن") }
    if draft.reel.captions[.youtube] == nil, let caption = folder.youTubeCaption { draft.reel.captions[.youtube] = caption; names.append("كابشن يوتيوب") }
    if let file = folder.cover { cover = file; names.append("الغلاف") }
    if !names.isEmpty { found = "جبنا من مجلد الفيديو: \(names.joined(separator: "، "))." }
  }

  func fail(_ error: any Error) { failure = Failure.text(error) }

  /// All or nothing: the reel is in the database with its own copy of the video, or everything stays as typed.
  func save(in library: Library, at now: Date) async -> UUID? {
    guard let video, !isSaving, !isChoosing else { return nil }
    var link = ReplyLink.parse(linkText)
    guard file != nil || link != nil || linkText.allSatisfy(\.isWhitespace) else {
      failure = Failure.badLink
      return nil
    }
    isSaving = true
    defer { isSaving = false }
    failure = nil
    if let site, let file {
      guard !file.file.title.allSatisfy(\.isWhitespace) else {
        failure = "اكتب اسم الملف على الموقع الأول."
        return nil
      }
      isUploading = true
      defer { isUploading = false }
      do { link = try await site.upload(file, keyword: draft.reel.replyKeyword ?? "") } catch {
        failure = (error as? SiteProblem)?.text ?? "مش قادرين نوصل لمكان المفاتيح على الماك. جرّب تاني."
        return nil
      }
    }
    let (id, draft) = (draft.reel.id, draft)  // as it was when the button was pressed
    do {
      let path = if let opened, opened.video == video { opened.reel.videoPath } else { try await library.media.addVideo(video, to: id) }
      let keyword = draft.reel.replyKeyword?.trimmingCharacters(in: .whitespacesAndNewlines)
      var reel = Reel(
        id: id, title: draft.reel.title, videoPath: path, caption: draft.reel.caption,
        replyKeyword: keyword?.isEmpty == false ? keyword : nil, replyLink: link,
        followersOnly: draft.reel.followersOnly, createdAt: opened?.reel.createdAt ?? now)
      (reel.coverPath, reel.captions) = (draft.reel.coverPath, draft.reel.captions)
      let comment = draft.reel.firstComment
      reel.firstComment = comment?.allSatisfy(\.isWhitespace) == false ? comment : nil
      reel.answers = link == nil ? .word : draft.reel.answers  // without a file there is nothing to answer with
      if site != nil, link != nil, !draft.hasKeyword, reel.answers == .word { reel.answers = .any }
      // One that cannot be read is only a missing cover.
      if reel.coverPath == nil, let cover { reel.coverPath = try? await library.media.setCover(cover, of: id) }
      do {
        _ = try await library.store.save(
          ReelDraft(reel: reel, platforms: draft.platforms, scheduledAt: draft.scheduledAt), at: now)
      } catch {
        if !isOpened { library.media.undoAdding(id) }
        throw error
      }
      library.media.keep(id)
      if let old = opened?.reel.videoPath, old != path { library.media.removeVideo(old, of: id) }
      if let idea { try? await library.store.finishIdea(idea.id) }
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
