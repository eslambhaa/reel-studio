import Foundation
import ReelStudioCore

extension Replies.State {
  enum Fix {
    case install, connect, signals, facebook, pageSignals

    var title: String {
      switch self {
      case .install: "شغّل الخدمة"
      case .connect: "اربط إنستجرام"
      case .signals: "شغّل الردود"
      case .facebook: "اربط الصفحة"
      case .pageSignals: "شغّل ردود فيسبوك"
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
        detail: "إنستجرام رفض يبعت الإشعارات لخدمتك، فاللي يدوس الزرار مش هيوصله الملف. دوس «شغّل الردود»، وهنمشي معاك في خطواتها.",
        fix: .signals, badge: Badge(text: "مش مؤكدة", icon: .help, ground: .warn, ink: .warnInk))
    case .unconfirmed:
      return Words(
        title: "الردود لسه مش مؤكدة",
        detail: "الخدمة بتشوف الكومنتات، بس إنستجرام لسه ما بعتلهاش أي إشعار. من غيره اللي يدوس الزرار مش هيوصله الملف. اكتب كومنت من حساب تاني، ولو فضلت كده دوس «شغّل الردود» وراجع خطواتها.",
        fix: .signals, badge: Badge(text: "مش مؤكدة", icon: .help, ground: .warn, ink: .warnInk))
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
  static let badAutoReplies = "ردود باقي الكومنتات: اكتب من رد لـ \(ReplyTexts.mostPublicReplies) ردود، ومفيش سطر فاضي أو أطول من 300 حرف."

  /// Setting up the service and connecting Instagram.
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
    case ServiceError.wrongKey, ServiceError.notOurs, ServiceError.missing: "الخدمة اتغيرت أو اتمسحت من حسابك. شغّلها تاني الأول."
    case ServiceError.refused("expired"): "ربط إنستجرام انتهى. اربطه تاني من صفحة الحسابات."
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
  /// What it was opened from: one reel can have a rule for each platform.
  let old: [ReplyRule]
  /// Not TikTok.
  var platform = Platform.instagram { didSet { if platform != oldValue { post = nil } } }
  var post: (id: String, title: String)?
  var keyword = ""
  var link = ""
  var followersOnly = true
  var answers = ReplyRule.Answers.word

  /// For the reel that went out last, which is chosen by itself.
  let isForNewest: Bool
  /// Chosen by hand.
  var isPicked = false

  init(forNewest isForNewest: Bool = false) { (id, old, self.isForNewest) = (UUID(), [], isForNewest) }
  init(_ rule: ReplyRule) { self.init([rule]) }

  init(_ rules: [ReplyRule]) {
    let first = rules.first { $0.onlyPlatform != .youtube } ?? rules[0]  // YouTube asks nobody to follow
    (id, old, isForNewest) = (first.id, rules, false)
    (keyword, link, followersOnly, answers) = (first.keyword, first.link.absoluteString, first.followersOnly, first.answers)
    platform = first.onlyPlatform ?? .instagram
  }

  var title: String { old.first?.title ?? (isForNewest ? "رد جديد" : "رد لريل قديم") }
  var isNew: Bool { old.isEmpty }
  var platforms: [Platform] { isNew ? [platform] : ReplyReel(rules: old).platforms }
  /// There the answer is a comment with the link in it, and no message.
  var isOnlyYouTube: Bool { platforms == [.youtube] }
  var isChanged: Bool {
    guard let first = old.first(where: { $0.id == id }) else { return isPicked || !keyword.isEmpty || !link.isEmpty || !followersOnly || answers != .word }
    return keyword != first.keyword || link != first.link.absoluteString || followersOnly != first.followersOnly || answers != first.answers
  }
  var linkIsBad: Bool { !link.allSatisfy(\.isWhitespace) && ReplyLink.parse(link) == nil }

  /// nil until it can be saved.
  var rule: ReplyRule? {
    guard ReplyRule.isGood(keyword: keyword, answersAll: answers == .any), let link = ReplyLink.parse(link) else { return nil }
    if let first = old.first(where: { $0.id == id }) { return filled(first, link) }
    return post.map {
      ReplyRule(id: id, title: $0.title, keyword: keyword, answers: answers, link: link, followersOnly: followersOnly, mediaIDs: platform == .instagram ? [$0.id] : [],
        videoIDs: platform == .youtube ? [$0.id] : [], pageIDs: platform == .facebook ? [$0.id] : [])
    }
  }

  /// The last reel, unless it has an answer already: a second one would never be used.
  mutating func chooseNewest(of posts: [AccountPost], answered: Set<String>) {
    if isForNewest, post == nil, let last = posts.first, !answered.contains(last.id) { post = (last.id, last.title) }
  }

  private func filled(_ rule: ReplyRule, _ link: URL) -> ReplyRule {
    var rule = rule
    (rule.link, rule.answers) = (link, answers)
    // Two platforms can differ in these, so they stay as each has them until they are changed here.
    let first = old.first { $0.id == id }
    if keyword != first?.keyword { rule.keyword = keyword }
    if followersOnly != first?.followersOnly { rule.followersOnly = followersOnly }
    return rule
  }

  /// All of it, for what is stored now: a switch may have been turned since it was opened. nil until it can be saved.
  func rules(over stored: [ReplyRule]) -> [ReplyRule]? {
    guard let rule else { return nil }
    return isNew ? [rule] : old.map { was in filled(stored.first { $0.id == was.id } ?? was, rule.link) }
  }
}

/// A line on the page. The same reel on two platforms is one line.
struct ReplyReel: Identifiable {
  let rules: [ReplyRule]
  var first: ReplyRule { rules[0] }
  var id: UUID { first.id }
  /// Anywhere: off has to mean that nobody is answered.
  var isOn: Bool { rules.contains(where: \.isOn) }

  var platforms: [Platform] {
    [(Platform.instagram, \ReplyRule.mediaIDs), (.facebook, \.pageIDs), (.youtube, \.videoIDs)].filter { _, ids in rules.contains { !$0[keyPath: ids].isEmpty } }.map(\.0)
  }

  func matches(_ words: String) -> Bool {
    let words = words.trimmingCharacters(in: .whitespaces)
    return words.isEmpty || [first.keyword, first.title].contains { $0.localizedCaseInsensitiveContains(words) }
  }

  /// `own`: reels of the app. Each has one rule for every platform already.
  static func group(_ rules: [ReplyRule], own: Set<UUID>) -> [ReplyReel] {
    var (keys, groups) = ([[String]](), [[String]: [ReplyRule]]())
    for rule in rules {
      let word = rule.keyword.trimmingCharacters(in: .whitespaces).lowercased()
      var key = own.contains(rule.id) ? [rule.id.uuidString] : [rule.title, word, rule.link.absoluteString, "\(rule.answers)"]
      // Two on one platform are two reels, however alike.
      while groups[key]?.contains(where: { $0.onlyPlatform == rule.onlyPlatform }) == true { key.append("") }
      if groups[key] == nil { keys.append(key) }
      groups[key, default: []].append(rule)
    }
    return keys.compactMap { groups[$0].map(ReplyReel.init) }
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
