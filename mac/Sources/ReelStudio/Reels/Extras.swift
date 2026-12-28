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
    case .story: "نفس الفيديو ينزل ستوري على إنستجرام بعد الريل. لحد 60 ثانية. الضغط عليه مابيفتحش الريل، لأن إنستجرام مابتسمحش بده للتطبيقات."
    case .folder: "لما تختار فيديو بالزرار (مش بالسحب)، بنقرا caption.txt وyoutube.txt وcover.png اللي جنبه، ونملا الفاضي بس."
    case .youTube: "نفس الكلمة على يوتيوب، والرد كومنت فيه رابط الملف، والرابط بيبان للكل. بيشتغل من خدمتك حتى والجهاز مقفول، ولحد 50 رد في اليوم. إذن قناتك بيتحفظ متشفّر على خدمتك."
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
      if answersYouTube, let text = model.replies.youTube.text {
        if [.needsSignIn, .needsService].contains(model.replies.youTube) {
          WarningRow(text: text)
          Button("افتح الحسابات") { Task { await model.show(.accounts) } }.buttonStyle(QuietButton())
        } else {
          Text(text).font(.plex(13)).foregroundStyle(.token(.muted))
        }
      }
    }
    .onChange(of: answersYouTube) {
      guard let store = model.library?.store else { return }
      Task { await model.replies.refresh(in: store) }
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

extension Replies.YouTubeState {
  var text: String? {
    switch self {
    case .off: nil
    case .needsService: "ردود يوتيوب محتاجة خدمتك تكون شغالة وآخر نسخة. شغّلها من صفحة الحسابات."
    case .needsSignIn: "ردود يوتيوب محتاجة إذن جديد. اربط قناتك تاني من صفحة الحسابات."
    case .on: "ردود يوتيوب شغالة."
    case .quota: "حصة جوجل خلصت النهارده. الردود هترجع لوحدها."
    case .offline: "خدمتك مش قادرة توصل ليوتيوب. بتجرّب تاني لوحدها."
    case .refused: "يوتيوب رافض الردود دلوقتي. خدمتك بتجرّب تاني كل ساعة."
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
    let words = Set(failure.split(separator: " "))
    func named(_ mark: String) -> String? {
      let names = [words.contains("comment\(mark)") ? "أول كومنت" : nil, words.contains("story\(mark)") ? "الاستوري" : nil].compactMap(\.self)
      return names.isEmpty ? nil : names.joined(separator: " و")
    }
    let missing = named("").map { "الريل نزل، بس من غير \($0). ممكن تعملها بإيدك من إنستجرام." }
    // It may be there, and doing it again would show it twice.
    let unsure = named("?").map { "الريل نزل، بس مش متأكدين من \($0). بص على إنستجرام الأول." }
    return missing == nil && unsure == nil ? nil : [missing, unsure].compactMap(\.self).joined(separator: " ")
  }
}
