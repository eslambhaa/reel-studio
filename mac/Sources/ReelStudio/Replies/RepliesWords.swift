import Foundation
import ReelStudioCore

extension Replies.State {
  enum Fix {
    case install, connect, facebook

    var title: String {
      switch self {
      case .install: "شغّل الخدمة"
      case .connect: "اربط إنستجرام"
      case .facebook: "اربط الصفحة"
      }
    }
  }

  struct Words {
    let title: String
    let detail: String
    var fix: Fix?
    var badge: Badge
  }

  func words(now: Date) -> Words {
    func off(_ title: String, _ detail: String, _ fix: Fix?) -> Words {
      Words(title: title, detail: detail, fix: fix, badge: Badge(text: "مش شغالة", icon: .alert, ground: .warn, ink: .warnInk))
    }
    func stopped(_ detail: String, _ fix: Fix?) -> Words {
      Words(
        title: "الردود وقفت", detail: detail, fix: fix,
        badge: Badge(text: "واقفة", icon: .close, ground: .bad, ink: .badInk))
    }
    switch self {
    case .loading:
      return Words(
        title: "بنشوف حالة الردود", detail: "ثواني.", badge: Badge(text: "لحظة", icon: .clock, ground: .fill, ink: .muted))
    case .notInstalled:
      return off("الردود لسه مش شغالة", "محتاجة خدمة صغيرة على حسابك المجاني في Cloudflare، عشان ترد والجهاز مقفول.", .install)
    case .notConnected:
      return off("الردود مستنية إنستجرام", "الخدمة جاهزة، وفاضل تربطها بحسابك.", .connect)
    case .working(let status):
      let account = status.username.map { " على @\($0)" } ?? ""
      guard let check = status.lastCheck else {
        return Words(
          title: "الردود بتبدأ", detail: "أول فحص للكومنتات\(account) خلال 5 دقايق.",
          badge: Badge(text: "بتبدأ", icon: .clock, ground: .info, ink: .infoInk))
      }
      return Words(
        title: "الردود شغالة", detail: "آخر فحص للكومنتات\(account): \(ArabicDate.text(check, now: now)).",
        badge: Badge(text: "شغالة", icon: .check, ground: .good, ink: .goodInk))
    case .unconfirmed(isSubscribed: false):
      return Words(
        title: "الردود لسه مش مؤكدة",
        detail: "إنستجرام رفض يبعت الإشعارات لخدمتك، فاللي يدوس الزرار مش هيوصله الملف. اتأكد إن تطبيقك عند Meta منشور، وإن الاشتراك في comments وmessages وmessaging_postbacks مفتوح، وبعدها اربط تاني.",
        fix: .connect, badge: Badge(text: "مش مؤكدة", icon: .help, ground: .warn, ink: .warnInk))
    case .unconfirmed:
      return Words(
        title: "الردود لسه مش مؤكدة",
        detail: "الخدمة بتشوف الكومنتات، بس إنستجرام لسه ما بعتلهاش أي إشعار. من غيره اللي يدوس الزرار مش هيوصله الملف. اكتب كومنت من حساب تاني، ولو فضلت كده راجع خطوة الإشعارات عند Meta.",
        fix: .connect, badge: Badge(text: "مش مؤكدة", icon: .help, ground: .warn, ink: .warnInk))
    case .stopped(.expired): return stopped("إنستجرام مابقاش يقبل الربط. اربطه تاني والردود هترجع.", .connect)
    case .stopped(.permission):
      return stopped("إنستجرام رافض الصلاحية. افتح تطبيقك عند Meta، وفعّل صلاحيات الكومنتات والرسايل، وبعدها اربط تاني. الكومنتات محفوظة يوم كامل.", .connect)
    case .stopped(.wrongSecret):
      return stopped("فيه إشعارات بتترفض، وغالبًا المفتاح السري للتطبيق اتنسخ غلط. انسخه تاني من Meta واربط من جديد.", .connect)
    case .stopped(.broken): return stopped("الخدمة بترد بخطأ. لو فضلت كده كام دقيقة، شغّلها تاني.", .install)
    case .stopped(.keys): return stopped("مش قادرين نقرا مفاتيح الخدمة من الجهاز. شغّل الخدمة واربط إنستجرام من جديد.", .install)
    case .stopped(.instagram):
      return stopped("الخدمة مش قادرة توصل لإنستجرام. بتحاول لوحدها كل 5 دقايق. لو طوّلت، اربط الحساب تاني.", .connect)
    case .stopped(.silent):
      return stopped("الخدمة مافحصتش الكومنتات من أكتر من نص ساعة. شغّلها تاني، ومش هتخسر حاجة.", .install)
    case .stopped(.notUpdated):
      return stopped("آخر تعديل في الكلمات ما وصلش للخدمة، فممكن ترد بالقديم. بنحاول تاني كل دقيقة.", nil)
    case .stopped(.notOurs):
      return stopped("الخدمة اتغيرت أو اتمسحت من حسابك. شغّلها تاني من هنا.", .install)
    case .unknown(isBehind: true):
      return Words(
        title: "آخر تعديل ما وصلش", detail: "مفيش اتصال بالخدمة، فهي لسه بترد بالكلمات القديمة. التعديل هيوصلها أول ما النت يرجع والتطبيق مفتوح.",
        badge: Badge(text: "مستني النت", icon: .alert, ground: .warn, ink: .warnInk))
    case .unknown:
      return Words(
        title: "مش عارفين حالة الردود", detail: "الجهاز مش قادر يوصل للخدمة. الردود مش محتاجة الجهاز، فغالبًا شغالة. اتأكد من النت.",
        badge: Badge(text: "مش مؤكد", icon: .help, ground: .warn, ink: .warnInk))
    }
  }
}

extension ReplyResult {
  var badge: Badge {
    switch self {
    case .sent: Badge(text: "الرسالة اتبعتت", icon: .check, ground: .info, ink: .infoInk)
    case .answered: Badge(text: "رد عام", icon: .reply, ground: .fill, ink: .muted)
    case .askedToFollow: Badge(text: "طلبنا يتابع", icon: .clock, ground: .warn, ink: .warnInk)
    case .fileSent: Badge(text: "الملف وصل", icon: .check, ground: .good, ink: .goodInk)
    case .failed: Badge(text: "ما اتأكدش الإرسال", icon: .alert, ground: .bad, ink: .badInk)
    }
  }
}

extension ReplyTexts.Part {
  var title: String {
    switch self {
    case .publicReplies: "الرد تحت الكومنت"
    case .opening: "أول رسالة"
    case .openingButton: "زرار أول رسالة"
    case .gate: "رسالة اللي مش متابع"
    case .gateButton: "زرار اللي مش متابع"
    case .final: "رسالة الملف"
    case .finalButton: "زرار الملف"
    }
  }
}

extension ReplyTexts.Problem {
  var text: String {
    switch self {
    case .empty(let part): "\(part.title): فاضي."
    case .tooLong(let part): "\(part.title): أطول من \(part.longest) حرف."
    case .tooManyPublicReplies: "الردود تحت الكومنت لحد \(ReplyTexts.mostPublicReplies)."
    case .badButton(let n): "زرار \(n == 0 ? "تاني" : "تالت"): محتاج اسم لحد \(ReplyTexts.Part.finalButton.longest) حرف، ولينك سليم."
    case .tooManyButtons: "لحد \(ReplyTexts.mostExtraButtons + 1) زراير في الرسالة."
    }
  }
}

extension Failure {
  /// Setting up the service and connecting Instagram.
  static func facebook(_ error: any Error) -> String {
    switch error {
    case ServiceError.refused("expired"): "فيسبوك رفض المفتاح. اعمل واحد جديد وانسخه كامل."
    case ServiceError.refused("unreachable"): "فيسبوك مش بيرد دلوقتي. جرّب تاني بعد دقيقة."
    case ServiceError.refused("no page"): "المفتاح ده مش شايف أي صفحة. اعمل واحد جديد، واختار صفحتك لما فيسبوك يسألك."
    case ServiceError.refused("refused"): "فيسبوك رفض المفتاح ده. اختار User Token مش اسم الصفحة، واتأكد إن الصلاحيات كلها فيه، وإن حسابك ليه دور في التطبيق."
    default: setup(error)
    }
  }

  static func setup(_ error: any Error) -> String {
    switch error {
    case InstallError.badKey: "المفتاح ده مش مظبوط. انسخه تاني من Cloudflare كامل."
    case InstallError.missingPermission: "المفتاح ناقصه صلاحية. لازم يكون فيه تعديل لـ Workers Scripts وWorkers KV Storage وD1."
    case InstallError.noAccount: "المفتاح مش مربوط بحساب. اعمل واحد جديد واختار حسابك فيه."
    case InstallError.severalAccounts: "المفتاح بيفتح أكتر من حساب. اعمل واحد لحساب واحد بس."
    case InstallError.notReady: "الخدمة اتركبت، ولسه العنوان بيشتغل. استنى دقيقة ودوس تاني."
    case InstallError.oldServiceStillOn: "خدمتك القديمة على حساب Cloudflare التاني لسه شغالة، ومش قادرين نوقفها. لو شغّلنا اتنين، الناس هيوصلها الرد مرتين. ادخل الحساب القديم وامسح reel-studio، وبعدها جرّب تاني."
    case InstallError.refused(let step): "رفض Cloudflare خطوة من التركيب. جرّب تاني بعد دقيقة، ولو اتكرر ابعت السطر ده للي بيساعدك:\n\u{2066}\(step)\u{2069}"
    case InstallError.offline, ServiceError.offline: "مش قادرين نوصل. اتأكد من النت وجرّب تاني."
    case ServiceError.broken: "الخدمة بترد بخطأ. جرّب تاني بعد دقيقة، ولو اتكرر شغّلها تاني."
    case ServiceError.full: "مساحة خدمتك المجانية مليانة. استنى ريل ينزل وجرّب تاني."
    case ServiceError.refused("short"): "المفتاح ده مؤقت وبيخلص بعد ساعات. اعمل مفتاح طويل المدة من Meta وجرّب تاني."
    case ServiceError.wrongKey, ServiceError.notOurs, ServiceError.missing: "الخدمة اتغيرت أو اتمسحت من حسابك. شغّلها تاني الأول."
    case ServiceError.refused("expired"): "إنستجرام رفض المفتاح. اعمل واحد جديد وانسخه كامل."
    case ServiceError.refused("unreachable"): "إنستجرام مش بيرد دلوقتي. جرّب تاني بعد دقيقة."
    case ServiceError.refused: "إنستجرام رفض البيانات دي. راجع كل خانة وجرّب تاني."
    default: "مانفعش نحفظ المفاتيح على الجهاز. جرّب تاني."
    }
  }
}

/// A word being added or changed.
struct RuleForm {
  /// The same however many times it is saved.
  let id: UUID
  private var old: ReplyRule?
  /// Not TikTok.
  var platform = Platform.instagram { didSet { if platform != oldValue { post = nil } } }
  var post: (id: String, title: String)?
  var keyword = ""
  var link = ""
  var followersOnly = true
  var answersAll = false

  init() { id = UUID() }

  init(_ rule: ReplyRule) {
    (id, old) = (rule.id, rule)
    (keyword, link, followersOnly) = (rule.keyword, rule.link.absoluteString, rule.followersOnly)
    answersAll = rule.answersAll
    platform = rule.onlyPlatform ?? .instagram
  }

  var title: String { old?.title ?? "رد لريل قديم" }
  var isNew: Bool { old == nil }
  var linkIsBad: Bool { !link.allSatisfy(\.isWhitespace) && ReplyLink.parse(link) == nil }

  /// nil until it can be saved.
  var rule: ReplyRule? {
    guard ReplyRule.isGood(keyword: keyword, answersAll: answersAll), let link = ReplyLink.parse(link) else { return nil }
    if var rule = old {
      (rule.keyword, rule.link, rule.followersOnly) = (keyword, link, followersOnly)
      rule.answersAll = answersAll
      return rule
    }
    return post.map {
      ReplyRule(id: id, title: $0.title, keyword: keyword, answersAll: answersAll, link: link, followersOnly: followersOnly, mediaIDs: platform == .instagram ? [$0.id] : [],
        videoIDs: platform == .youtube ? [$0.id] : [], pageIDs: platform == .facebook ? [$0.id] : [])
    }
  }
}

/// Everything the service did with one person on one reel: a message, a request to follow and a file are one line.
struct ReplyVisit: Identifiable, Equatable {
  /// The last thing that happened.
  let last: ReplyLogEntry
  /// What they wrote.
  var comment: String
  var id: Int { last.id }

  /// Both newest first. Without a name nobody can be told apart, so each stays on its own.
  static func group(_ log: [ReplyLogEntry]) -> [ReplyVisit] {
    var visits: [ReplyVisit] = []
    var places: [String: Int] = [:]
    for entry in log {
      let key = "\(entry.username)|\(entry.ruleID)"
      if !entry.username.isEmpty, let place = places[key] {
        if visits[place].comment.isEmpty { visits[place].comment = entry.comment }
      } else {
        places[key] = visits.count
        visits.append(ReplyVisit(last: entry, comment: entry.comment))
      }
    }
    return visits
  }
}
