import ReelStudioCore
import SwiftUI

/// What not everybody needs. Each is off until it is turned on in the settings, and until then nothing of it is shown.
/// Once on, new reels start with it, and one reel can still go without.
enum Extra: String, CaseIterable {
  case everyComment, firstComment, story, folder, facebook, youTube

  var key: String { "extra.\(rawValue)" }
  func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

  var title: String {
    switch self {
    case .everyComment: "الملف لأي كومنت"
    case .firstComment: "أول كومنت"
    case .story: "تذكير بالاستوري"
    case .folder: "الكلام من مجلد الفيديو"
    case .facebook: "الرد على كومنتات فيسبوك"
    case .youTube: "الرد على كومنتات يوتيوب"
    }
  }

  var detail: String {
    switch self {
    case .everyComment: "أي حد يكتب أي حاجة توصله الرسالة، مش الكلمة بس. مرة واحدة لكل شخص على كل ريل."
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
          if [.needsPermission, .needsMessages, .unheard].contains(model.replies.facebook) { FacebookReplySteps(model: model) }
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

/// What Meta wants before it tells the service about a page's comments. On the app the user already made for Instagram.
struct FacebookReplySteps: View {
  let model: AppModel

  var body: some View {
    Steps(Self.steps)
    if let forMeta = model.replies.forMeta {
      CopyRow(title: "عنوان الإشعارات", value: forMeta.webhook)
      CopyRow(title: "كلمة التأكيد", value: forMeta.word, isSecret: true)
      CopyRow(title: "عنوان سياسة الخصوصية", value: forMeta.privacy)
    }
    Button("افتح تطبيقاتك") { NSWorkspace.shared.open(SetupLinks.meta) }.buttonStyle(QuietButton())
  }

  static let steps = [
    "افتح تطبيقك عند Meta. من Use cases ضيف Engage with customers on Messenger from Meta، ودوس Customize.",
    "ضيف الصلاحيات دي: pages_messaging وpages_manage_metadata. ومن Manage everything on your Page ضيف pages_manage_engagement وpages_read_user_content.",
    "من Webhooks اختار Page، والصق العنوان وكلمة التأكيد اللي تحت، ودوس Verify and save. وبعدها دوس Subscribe قدام feed وmessages وmessaging_postbacks.",
    "من App settings ثم Basic الصق عنوان سياسة الخصوصية اللي تحت واحفظ. وبعدها من Publish انشر التطبيق. من غير النشر فيسبوك مش بيبلّغ بالكومنت أول ما يتكتب.",
    "من إعدادات صفحتك على فيسبوك افتح How people find and contact you، وشغّل Allow people to message your Page.",
    "اعمل مفتاح جديد للصفحة بالصلاحيات دي مع القديمة، واربطها تاني من صفحة الحسابات.",
    "من غير مراجعة Meta للتطبيق، ماسنجر بيوصّل الرسايل للي ليهم دور في التطبيق بس. ضيف حساب التجربة من App roles.",
    "اكتب كومنت تجربة على ريل في الصفحة من الحساب ده. أول ما يوصل، السطر ده هيتغيّر لـ «شغالة».",
  ]
}

extension Replies.FacebookState {
  var text: String? {
    switch self {
    case .off: nil
    case .needsService: "ردود فيسبوك محتاجة خدمتك تكون شغالة وآخر نسخة. شغّلها من صفحة الحسابات."
    case .needsInstagram: "ردود فيسبوك محتاجة المفتاح السري لتطبيق الصفحة. اربط إنستجرام على نفس التطبيق، أو اربط الصفحة تاني واكتبه."
    case .needsPage: "ردود فيسبوك محتاجة صفحتك تكون مربوطة. اربطها من صفحة الحسابات."
    case .needsPermission: "ردود فيسبوك ناقصها صلاحيات عند Meta. اعمل الخطوات دي:"
    case .needsMessages: "فيسبوك رافض يبعت رسايل للي بيكتبوا. من إعدادات صفحتك افتح How people find and contact you، وشغّل Allow people to message your Page. ولو شغالة، راجع صلاحية pages_messaging:"
    case .expired: "ربط الصفحة انتهى. اربطها تاني من صفحة الحسابات."
    case .offline: "خدمتك مش قادرة توصل لفيسبوك. بتجرّب تاني لوحدها."
    case .unheard: "فيسبوك لسه ما بلّغش خدمتك بأي كومنت، فالزراير مش هتشتغل ومش هنرد على حد. راجع الخطوات دي:"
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

/// Under the word.
struct EveryCommentRow: View {
  @Binding var isOn: Bool
  @AppStorage(Extra.everyComment.key) private var isOffered = false

  var body: some View {
    if isOffered || isOn { SwitchRow(title: "لأي كومنت", detail: "مش الكلمة بس. رسالة واحدة لكل شخص.", isOn: $isOn) }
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
  var name: String { keyword.isEmpty ? "أي كومنت" : answersAll ? "«\(keyword)» وأي كومنت" : "«\(keyword)»" }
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
