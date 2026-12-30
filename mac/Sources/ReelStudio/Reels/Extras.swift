import ReelStudioCore
import SwiftUI

/// What not everybody needs. Each is off until it is turned on in the settings, and until then nothing of it is shown.
/// Once on, new reels start with it, and one reel can still go without.
enum Extra: String, CaseIterable {
  case firstComment, story, folder, facebook, youTube

  var key: String { "extra.\(rawValue)" }
  func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

  var title: String {
    switch self {
    case .firstComment: "أول كومنت"
    case .story: "تذكير بالاستوري"
    case .folder: "الكلام من مجلد الفيديو"
    case .facebook: "الرد على كومنتات فيسبوك"
    case .youTube: "الرد على كومنتات يوتيوب"
    }
  }

  var detail: String {
    switch self {
    case .firstComment: "تكتب كومنت مع الريل، وينزل باسمك تحته على إنستجرام أول ما يتنشر."
    case .story: "لما ريل ينزل على إنستجرام، نفكّرك تشاركه ستوري من موبايلك. دي الطريقة الوحيدة اللي الضغط عليها يفتح الريل."
    case .folder: "لما تختار فيديو بالزرار (مش بالسحب)، بنقرا caption.txt وyoutube.txt وcover.png اللي جنبه، ونملا الفاضي بس."
    case .facebook: "زي إنستجرام: الكلمة، ورد تحت الكومنت، ورسالة على ماسنجر بنفس الزراير. فيسبوك مابيقولش مين متابع الصفحة، فاللي يدوس «تابعت» الملف بيوصله."
    case .youTube: "نفس الكلمة على يوتيوب، والرد كومنت فيه رابط الملف، والرابط بيبان للكل. لفيديو قديم على قناتك: من صفحة الردود دوس «رد لريل قديم» واختار يوتيوب. بيشتغل من خدمتك حتى والجهاز مقفول، ولحد 50 رد في اليوم. إذن قناتك بيتحفظ متشفّر على خدمتك."
    }
  }
}

struct ExtrasCard: View {
  let model: AppModel
  @AppStorage(Extra.youTube.key) private var answersYouTube = false
  @AppStorage(Extra.facebook.key) private var answersFacebook = false
  @AppStorage(Extra.story.key) private var remindsOfStory = false

  var body: some View {
    Card("مميزات زيادة", .add) {
      Text("اللي تقفله مابيظهرش في صفحة الريل.").font(.plex(13)).foregroundStyle(.token(.muted))
      ForEach(Extra.allCases, id: \.self) { extra in
        if extra != Extra.allCases.first { Rectangle().fill(.token(.border)).frame(height: 1) }
        ExtraSwitch(extra: extra)
      }
      if answersFacebook, let text = model.replies.facebook.text {
        if [.on, .offline].contains(model.replies.facebook) {
          Text(text).font(.plex(13)).foregroundStyle(.token(.muted))
        } else {
          WarningRow(text: text)
          if model.needsPageSignals { Button(Replies.State.Fix.pageSignals.title) { Task { await model.open(.pageSignals) } }.buttonStyle(QuietButton()) }
          if [.needsService, .needsInstagram, .needsPage, .needsPermission, .expired].contains(model.replies.facebook) {
            Button("افتح الحسابات") { Task { await model.show(.accounts) } }.buttonStyle(QuietButton())
          }
        }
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
    .onChange(of: remindsOfStory) { if remindsOfStory { Notice.ask() } }
    .onChange(of: [answersYouTube, answersFacebook]) {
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

extension Replies.FacebookState {
  var text: String? {
    switch self {
    case .off: nil
    case .needsService: "ردود فيسبوك محتاجة خدمتك تكون شغالة وآخر نسخة. شغّلها من صفحة الحسابات."
    case .needsInstagram: "ردود فيسبوك محتاجة المفتاح السري لتطبيق الصفحة. اربط إنستجرام على نفس التطبيق، أو اربط الصفحة تاني من صفحة الحسابات."
    case .needsPage: "ردود فيسبوك محتاجة صفحتك تكون مربوطة. اربطها من صفحة الحسابات."
    case .needsPermission: "ردود فيسبوك ناقصها صلاحيات عند Meta. اربط الصفحة تاني من صفحة الحسابات، ووافق على كل الصلاحيات."
    case .needsMessages: "فيسبوك رافض يبعت رسايل للي بيكتبوا. اسمح برسايل صفحتك. ولو مسموح بيها، اربط الصفحة تاني من صفحة الحسابات."
    case .expired: "ربط الصفحة انتهى. اربطها تاني من صفحة الحسابات."
    case .offline: "خدمتك مش قادرة توصل لفيسبوك. بتجرّب تاني لوحدها."
    case .unheard: "فيسبوك لسه ما بلّغش خدمتك بأي كومنت، فالزراير مش هتشتغل ومش هنرد على حد."
    case .on: "ردود فيسبوك شغالة."
    }
  }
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

extension ReplyRule.Answers {
  /// From the strictest.
  static let inOrder = [Self.word, .similar, .any]

  var title: String {
    switch self {
    case .word: "الكلمة بالظبط"
    case .similar: "كلمة شبهها"
    case .any: "أي كومنت"
    }
  }

  var detail: String {
    switch self {
    case .word: "لازم الكلمة نفسها. الهمزات و«ال» والحروف الكبيرة مش بتفرق."
    case .similar: "بيعدّي غلطات الكتابة والحروف المكررة. ممكن يمسك كلمة قريبة منها قصدها حاجة تانية."
    case .any: "أي حد يكتب أي حاجة. رسالة واحدة لكل شخص على كل ريل."
    }
  }
}

/// Under the word: what a comment has to say, and a place to try one.
struct AnswersRow: View {
  @Binding var answers: ReplyRule.Answers
  let keyword: String
  @State private var comment = ""
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("يرد على").font(.plex(15, .semibold))
      if isEnabled {
        Choices(options: ReplyRule.Answers.inOrder, choice: $answers, title: \.title, isSmall: true)
        Text(answers.detail).font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
        if answers != .any, ReplyRule.isGood(keyword: keyword) {
          LabeledField(title: "جرّب كومنت", text: $comment, prompt: "اكتب زي ما الناس بتكتب").padding(.top, 8)
          if !comment.allSatisfy(\.isWhitespace) {
            let isAnswered = WordMatch.answers(answers, keyword: keyword, text: comment)
            HStack(spacing: 8) {
              IconView(isAnswered ? .check : .close, size: 16)
              Text(isAnswered ? "هيرد عليه" : "مش هيرد عليه").font(.plex(13))
            }
            .foregroundStyle(.token(isAnswered ? .goodInk : .muted)).accessibilityElement(children: .combine)
          }
        }
      } else {
        Text(answers.title).font(.plex(15)).frame(minHeight: 44)
      }
    }
  }
}

/// Under the platforms. Instagram's.
struct PublishExtras: View {
  @Binding var draft: ReelDraft
  @AppStorage(Extra.firstComment.key) private var offersComment = false

  var body: some View {
    if draft.platforms.contains(.instagram) {
      if offersComment || draft.reel.firstComment != nil {
        LabeledField(title: "أول كومنت على إنستجرام", text: $draft.reel.firstComment.orEmpty, prompt: "اختياري", lines: 2)
      }
    }
  }
}

extension ReplyRule {
  /// What it answers.
  var name: String { keyword.isEmpty ? "أي كومنت" : answersAll ? "«\(keyword)» وأي كومنت" : answers == .similar ? "«\(keyword)» وشبهها" : "«\(keyword)»" }
}

extension Post {
  /// It is out, and something after it was not.
  var extraText: String? { status == .published ? delivery.failure.flatMap(Self.extraText) : nil }

  /// `failure`: the service's own word for what was not done.
  static func extraText(_ failure: String) -> String? {
    switch failure {
    case "comment": "الريل نزل، بس أول كومنت ما اتكتبش. اكتبه بإيدك من إنستجرام."
    // It may be there, and writing it again would show it twice.
    case "comment?": "الريل نزل، بس مش متأكدين إن أول كومنت اتكتب. بص على إنستجرام الأول."
    default: nil
    }
  }
}
