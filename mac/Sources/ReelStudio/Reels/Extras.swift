import ReelStudioCore
import SwiftUI

/// What not everybody needs. Each is off until it is turned on in the settings, and until then nothing of it is shown.
/// Once on, new reels start with it, and one reel can still go without.
enum Extra: String, CaseIterable {
  case everyComment, firstComment, story, folder, youTube

  var key: String { "extra.\(rawValue)" }
  func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

  var title: String {
    switch self {
    case .everyComment: "الملف لأي كومنت"
    case .firstComment: "أول كومنت"
    case .story: "الريل ستوري كمان"
    case .folder: "الكلام من مجلد الفيديو"
    case .youTube: "الرد على كومنتات يوتيوب"
    }
  }

  var detail: String {
    switch self {
    case .everyComment: "أي حد يكتب أي حاجة توصله الرسالة، مش الكلمة بس. مرة واحدة لكل شخص على كل ريل."
    case .firstComment: "تكتب كومنت مع الريل، وينزل باسمك تحته على إنستجرام أول ما يتنشر."
    case .story: "نفس الفيديو ينزل ستوري على إنستجرام بعد الريل. لحد 60 ثانية، ومن غير رابط."
    case .folder: "لما تختار فيديو، بنقرا caption.txt وyoutube.txt وcover.png اللي جنبه، ونملا الفاضي بس."
    case .youTube: "نفس الكلمة على يوتيوب، والرد كومنت فيه رابط الملف، والرابط بيبان للكل. بيشتغل والتطبيق مفتوح بس، ولحد 50 رد في اليوم."
    }
  }
}

struct ExtrasCard: View {
  let model: AppModel
  @AppStorage(Extra.youTube.key) private var answersYouTube = false

  var body: some View {
    Card("مميزات زيادة", .add) {
      Text("اللي تقفله مابيظهرش في صفحة الريل.").font(.plex(13)).foregroundStyle(.token(.muted))
      ForEach(Extra.allCases, id: \.self) { extra in
        if extra != Extra.allCases.first { Rectangle().fill(.token(.border)).frame(height: 1) }
        ExtraSwitch(extra: extra)
      }
      if answersYouTube, let text = model.publisher.youTubeReplies.state.text {
        if model.publisher.youTubeReplies.state == .needsSignIn {
          WarningRow(text: text)
          Button("افتح الحسابات") { Task { await model.show(.accounts) } }.buttonStyle(QuietButton())
        } else {
          Text(text).font(.plex(13)).foregroundStyle(.token(.muted))
        }
      }
    }
  }
}

private struct ExtraSwitch: View {
  let extra: Extra
  @AppStorage private var isOn: Bool

  init(extra: Extra) {
    self.extra = extra
    _isOn = AppStorage(wrappedValue: false, extra.key)
  }

  var body: some View { SwitchRow(title: extra.title, detail: extra.detail, isOn: $isOn) }
}

extension YouTubeReplies.State {
  var text: String? {
    switch self {
    case .off: nil
    case .needsSignIn: "ردود يوتيوب محتاجة إذن جديد. اربط قناتك تاني من صفحة الحسابات."
    case .on(let count): count == 0 ? "ردود يوتيوب شغالة." : "ردود يوتيوب شغالة. آخر 24 ساعة: \(count)."
    case .resting: "حصة جوجل خلصت النهارده. الردود هترجع لوحدها."
    case .offline: "مش قادرين نوصل ليوتيوب. بنجرّب تاني لوحدنا."
    case .refused: "يوتيوب مارضيش يورّينا الكومنتات. بنجرّب تاني لوحدنا."
    }
  }
}

/// Under the word.
struct EveryCommentRow: View {
  @Binding var isOn: Bool
  @AppStorage(Extra.everyComment.key) private var isOffered = false

  var body: some View {
    if isOffered || isOn { SwitchRow(title: "لأي كومنت", detail: "مش الكلمة بس. رسالة واحدة لكل شخص.", isOn: $isOn) }
  }
}

/// Under the platforms. Both are Instagram's.
struct PublishExtras: View {
  @Binding var draft: ReelDraft
  @AppStorage(Extra.firstComment.key) private var offersComment = false
  @AppStorage(Extra.story.key) private var offersStory = false

  var body: some View {
    if draft.platforms.contains(.instagram) {
      if offersComment || draft.reel.firstComment != nil {
        LabeledField(title: "أول كومنت على إنستجرام", text: $draft.reel.firstComment.orEmpty, prompt: "اختياري", lines: 2)
      }
      if (offersStory || draft.reel.sharesStory) && !draft.reel.isCarousel {
        SwitchRow(title: "ينزل ستوري كمان", detail: "نفس الفيديو على إنستجرام، بعد الريل.", isOn: $draft.reel.sharesStory)
      }
    }
  }
}

extension ReplyRule {
  /// What it answers.
  var name: String { keyword.isEmpty ? "أي كومنت" : answersAll ? "«\(keyword)» وأي كومنت" : "«\(keyword)»" }
}

extension Post {
  /// It is out, and something after it was not.
  var extraText: String? { status == .published ? delivery.failure.flatMap(Self.extraText) : nil }

  /// `failure`: the service's own words for what was not done.
  static func extraText(_ failure: String) -> String? {
    let missing = [failure.contains("comment") ? "أول كومنت ما اتكتبش" : nil, failure.contains("story") ? "الاستوري ما نزلتش" : nil].compactMap(\.self)
    return missing.isEmpty ? nil : "الريل نزل، بس \(missing.joined(separator: "، و")). اعملها بإيدك من إنستجرام."
  }
}
