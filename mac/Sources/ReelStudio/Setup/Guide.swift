import Foundation
import ReelStudioCore

/// What has to be done at Meta, one press on each screen. The picture shows where.
enum Guide: String, CaseIterable {
  case instagram, replies
  /// The page on Instagram's app, and on one of its own.
  case shared, facebook
  /// The page's signals, which have an address of their own at Meta.
  case pageReplies

  var place: Platform { self == .instagram || self == .replies ? .instagram : .facebook }

  struct Screen: Equatable {
    /// The picture's name too.
    let id: String
    /// The press, in the user's words. `detail` adds what the picture cannot say.
    let title, detail: String
    var page: Page?
    var copy: Copy?
    var end = End.done("عملتها")
    /// Chosen or turned on at Meta, by its own names, for who cannot see the picture.
    var names: [String] = []
  }
  enum Page { case creation, basic, roles, invites, configuration, login, useCases, page, messages, back, publish, messenger, pageSettings }
  enum Copy { case connected, webhook, word, privacy }
  enum End: Equatable { case done(String), address, secret, link }

  /// Each opens at the very place, so nothing is looked for in Meta's menus. Opened on a real app on 2026-12-29.
  static func url(_ page: Page, app: String?) -> URL {
    let path: String
    switch page {
    case .invites: return URL(string: "https://www.instagram.com/accounts/manage_access/")!
    case .pageSettings: return URL(string: "https://www.facebook.com/settings/?tab=how_people_find_and_contact_you")!
    case .creation: return URL(string: "https://developers.facebook.com/apps/creation/")!
    case .basic: path = "settings/basic/"
    case .roles: path = "roles/roles/"
    case .configuration: path = "create-login-configuration/"
    case .page: path = "use_cases/customize/?use_case_enum=PAGES_API"
    case .messages: path = "use_cases/customize/?use_case_enum=FACEBOOK_MESSAGING"
    case .messenger: path = "use_cases/customize/messenger_api_settings/?use_case_enum=FACEBOOK_MESSAGING"
    case .login: path = "use_cases/customize/Unified-Login-API-Setup/?use_case_enum=INSTAGRAM_BUSINESS"
    case .useCases: path = "use_cases/"
    case .back: path = "business-login/settings/"
    case .publish: path = "go_live/"
    }
    return app.flatMap { MetaApp.isNumber($0) ? URL(string: "https://developers.facebook.com/apps/\($0)/\(path)") : nil } ?? SetupLinks.meta
  }

  /// No line starts with a Latin word: it would be laid out backwards.
  var screens: [Screen] {
    let name = Screen(id: "name", title: "اكتب أي اسم، ودوس Next", detail: "الاسم ليك انت بس. وسيب الإيميل زي ما هو.", page: .creation)
    let app = [
      Screen(id: "business", title: "اختار نشاطك، ودوس Next", detail: "لو القايمة فاضية، دوس Create a business portfolio، واعمله باسمك. مجاني."),
      Screen(id: "finish", title: "دوس Next، وبعدها Create app", detail: "ممكن يطلب باسورد فيسبوك. ده عند Meta بس، ومش بيوصلنا."),
      Screen(id: "address", title: "انسخ العنوان اللي فوق في المتصفح", detail: "منه هنعرف تطبيقك، ونفتحلك كل صفحة بعد كده على طول.", end: .address),
      Screen(id: "secret", title: "دوس Show، وانسخ اللي هيظهر", detail: "ده مفتاحك السري. بيتحفظ مشفّر في خدمتك انت، وماتبعتوش لحد.", page: .basic, end: .secret),
    ]
    let boxes = ["Manage everything on your Page", "Engage with customers on Messenger from Meta"]
    let places = "الأول في Content management، والتاني في Business messaging."
    let publish = Screen(id: "publish", title: "دوس Publish", detail: "الزرار تحت خالص. من غيره الناس مش هتشوف ولا هيوصلها حاجة.", page: .publish, end: .done("نشرته"))
    let page = [
      Screen(id: "page", title: "دوس Add قدام الخمسة دول", detail: "انزل في الصفحة لحد ما تلاقيهم. اللي مكتوب قدامه Actions خلصان.", page: .page, end: .done("ضفتها"),
        names: ["pages_manage_posts", "pages_read_engagement", "pages_manage_engagement", "pages_read_user_content", "read_insights"]),
      Screen(id: "messages", title: "دوس Add قدام الاتنين دول كمان", detail: "نفس الطريقة، في صفحة الرسايل.", page: .messages, end: .done("ضفتهم"), names: ["pages_messaging", "pages_manage_metadata"]),
      Screen(id: "back", title: "الصق العنوان هنا، ودوس Save changes", detail: "الخانة اسمها Valid OAuth Redirect URIs. العنوان بيتنسخ لوحده.", page: .back, copy: .connected, end: .done("حفظته")),
      publish,
    ]
    switch self {
    case .instagram:
      return [name, Screen(id: "create", title: "دوس Content management، وعلّم على إنستجرام", detail: "اسمه Manage messaging & content on Instagram. وبعدها Next.")] + app + [
        Screen(id: "invite", title: "ضيف حسابك على إنستجرام", detail: "دوس Add People، واختار Instagram Tester، واكتب اسم حسابك، ودوس Add.", page: .roles, end: .done("ضفته")),
        Screen(id: "accept", title: "افتح دعوات المختبرين، واقبلها", detail: "في إنستجرام بنفس الحساب. اسمها بالإنجليزي Tester invites.", page: .invites, end: .done("قبلتها")),
        Screen(id: "configuration", title: "اكتب أي اسم، ودوس Next", detail: "ودوس Next كمان مرتين من غير ما تختار حاجة، لحد Access token.", page: .configuration),
        Screen(id: "token", title: "علّم على الاتنين دول، ودوس Next", detail: "علّم على Never مش 60 days، عشان الربط مايقفش بعد شهرين.", names: ["System-user access token", "Never"]),
        Screen(id: "assets", title: "علّم على Instagram accounts، ودوس Next", detail: "سيب الباقي زي ما هو."),
        Screen(id: "permissions", title: "علّم على الخمسة بتوع instagram", detail: "دوس على القايمة، وعلّم عليهم، وبعدها دوس Create.",
          names: ["instagram_basic", "instagram_content_publish", "instagram_manage_comments", "instagram_manage_insights", "instagram_manage_messages"]),
        Screen(id: "redirect", title: "الصق العنوان هنا، ودوس Save", detail: "الخانة اسمها Register a new redirect URL. العنوان بيتنسخ لوحده.", page: .login, copy: .connected, end: .done("حفظته")),
        Screen(id: "link", title: "دوس Copy، من نفس الصفحة", detail: "اللي قدام Login URL. دي آخر حاجة هتنسخها.", end: .link),
      ]
    case .replies:
      return [
        Screen(id: "webhook", title: "الصق العنوان في أول خانة", detail: "افتح Configure webhooks من تحت. العنوان بيتنسخ لوحده.", page: .login, copy: .webhook, end: .done("لصقته")),
        Screen(id: "word", title: "الصق كلمة التأكيد في اللي تحتها", detail: "وبعدها دوس Verify and save.", copy: .word, end: .done("حفظتهم")),
        Screen(id: "fields", title: "افتح الزرار قدام التلاتة دول", detail: "من الجدول اللي تحت، لحد ما يتكتب Subscribed.", end: .done("فتحتهم"), names: ["comments", "messages", "messaging_postbacks"]),
        publish,
      ]
    case .pageReplies:
      return [
        Screen(id: "pageWebhook", title: "افتح السهم، والصق العنوان في أول خانة", detail: "لو فيها عنوان قديم، امسحه. الجديد بيتنسخ لوحده.", page: .messenger, copy: .webhook, end: .done("لصقته")),
        Screen(id: "pageWord", title: "الصق كلمة التأكيد في اللي تحتها", detail: "وبعدها دوس Verify and save.", copy: .word, end: .done("حفظتهم")),
        Screen(id: "pageFields", title: "افتح الزرار قدام التلاتة دول", detail: "من الجدول اللي تحت في نفس الصفحة، لحد ما يتكتب Subscribed.", end: .done("فتحتهم"), names: ["feed", "messages", "messaging_postbacks"]),
        Screen(id: "pageMessages", title: "اسمح للناس تبعت رسايل لصفحتك", detail: "ادخل بصفحتك الأول من صورتك اللي فوق. من غيره فيسبوك بيرفض يوصّل الملف.", page: .pageSettings, end: .done("مفتوح"),
          names: ["Allow people to message your Page"]),
      ]
    case .shared:
      return [
        Screen(id: "add", title: "دوس Add use cases", detail: "عشان نضيف فيسبوك لنفس تطبيقك.", page: .useCases, end: .done("فتحتها")),
        Screen(id: "boxes", title: "علّم على الاتنين دول، ودوس Save", detail: places, end: .done("ضفتهم"), names: boxes),
      ] + page
    case .facebook:
      return [name, Screen(id: "boxes", title: "علّم على الاتنين دول، ودوس Next", detail: places, names: boxes)] + app + page
    }
  }
}

/// Where the user stands, and what they pasted.
extension MetaLogin {
  func guide(_ place: Platform, apps: [Platform: String], instagrams: String?) -> Guide {
    if place == .instagram { return .instagram }
    return instagrams != nil && !(hasOwnApp ?? (apps[.facebook].map { $0 != instagrams } ?? false)) ? .shared : .facebook
  }

  /// The service has this very app from the last time, so only the button is needed.
  func isKnown(_ guide: Guide, apps: [Platform: String], instagrams: String?) -> Bool {
    guard guide != .replies, guide != .pageReplies, let known = apps[guide.place] else { return false }
    if guide == .shared { return known == instagrams }
    if guide == .facebook && hasOwnApp == true && known == instagrams { return false }  // it moves to another
    return numbers["\(guide.place.rawValue) app"] ?? known == known
  }

  /// `connected`: the service's own address.
  func key(_ guide: Guide, _ connected: String) -> String { "\(guide.rawValue) \(connected)" }

  /// The first thing that is missing, and else the first that is not done. After the last: only the button is left.
  /// `known`: the service has the app from the last time, so nothing is.
  func at(_ guide: Guide, _ connected: String, known: Bool) -> Int {
    let screens = guide.screens
    if let shown = shown[guide]?.index { return min(max(shown, 0), screens.count) }
    if known { return screens.count }
    let done = min(done[key(guide, connected)] ?? 0, screens.count)
    return screens[..<done].firstIndex { !has($0.end, guide.place) } ?? done
  }

  func has(_ end: Guide.End, _ place: Platform) -> Bool {
    switch end {
    case .done: true
    case .address: numbers["\(place.rawValue) app"] != nil
    case .secret: secrets[place]?.isEmpty == false
    case .link: numbers["\(place.rawValue) config"] != nil
    }
  }

  func finish(_ index: Int, of guide: Guide, _ connected: String) {
    done[key(guide, connected)] = max(done[key(guide, connected)] ?? 0, index + 1)
    shown[guide] = shown[guide].flatMap { $0.walks && index + 1 < guide.screens.count ? (index + 1, true) : nil }
  }

  /// Back to `index`, and from there one by one. After a restart too.
  func walk(from index: Int, _ guide: Guide, _ connected: String) {
    shown[guide] = (index, true)
    done[key(guide, connected)] = min(done[key(guide, connected)] ?? 0, index)
  }

  /// All of Meta's screens for the signals, from the first.
  func restart(_ guide: Guide) {
    if guide == .replies { repliesAsked = nil }
    shown[guide] = nil
    done = done.filter { !$0.key.hasPrefix("\(guide.rawValue) ") }
  }

  /// The screens after the address were done for another app.
  private func forget(_ place: Platform) {
    (secrets[place], numbers["\(place.rawValue) config"]) = (nil, nil)
    for guide in [Guide.instagram, .facebook] where guide.place == place {
      let address = guide.screens.firstIndex { $0.end == .address } ?? 0
      for (key, count) in done where key.hasPrefix(guide.rawValue) { done[key] = min(count, address) }
      shown[guide] = nil
    }
  }

  /// nil: what the service has. It has the configuration of an app it knows, too.
  func app(_ place: Platform, known: String?) -> MetaApp? {
    guard let id = numbers["\(place.rawValue) app"] else { return nil }
    let config = place == .instagram ? numbers["\(place.rawValue) config"] : nil
    guard let secret = secrets[place], !secret.isEmpty else { return config != nil && id == known ? MetaApp(appId: id, configId: config) : nil }
    return place == .instagram && config == nil && id != known ? nil : MetaApp(appId: id, appSecret: secret, configId: config)
  }

  /// To where a refusal is put right.
  func goBack(to end: Guide.End, _ guide: Guide) { shown[guide] = guide.screens.firstIndex { $0.end == end }.map { ($0, false) } }

  /// Only that screen, and then on from where it was.
  func goBack(to id: String, _ guide: Guide) { shown[guide] = guide.screens.firstIndex { $0.id == id }.map { ($0, false) } }

  /// Checked at once. nil: taken. `known`: the app the service has, when only the secret is typed again.
  func paste(_ text: String, for end: Guide.End, _ place: Platform, known: String?, _ service: ReplyService?) async -> String? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    switch end {
    case .done: break
    case .address:
      guard let id = MetaApp.number(inAddress: text) else { return "ده مش عنوان تطبيقك. افتح التطبيق عند Meta، وانسخ العنوان كله من فوق." }
      if numbers["\(place.rawValue) app"] ?? known != id { forget(place) }
      numbers["\(place.rawValue) app"] = id
    case .link:
      guard let link = MetaApp(loginLink: text) else { return "ده مش الرابط. انسخه من زرار النسخ اللي جنب Login URL." }
      if let id = numbers["\(place.rawValue) app"] ?? known, id != link.appId { return "الرابط ده لتطبيق تاني غير اللي بدأت بيه." }
      (numbers["\(place.rawValue) app"], numbers["\(place.rawValue) config"]) = (link.appId, link.configId)
    case .secret:
      guard !text.isEmpty, text.count <= 200, !text.contains(where: \.isWhitespace), !text.contains("/") else { return "ده مش المفتاح السري. دوس Show، وانسخ اللي هيظهر بس." }
      guard let id = numbers["\(place.rawValue) app"] ?? known else { return "ارجع خطوة، والصق عنوان تطبيقك الأول." }
      do {
        let hasPrivacy = try await service?.tryApp(MetaApp(appId: id, appSecret: text)) ?? false
        withPrivacy = withPrivacy.filter { $0 != id } + (hasPrivacy ? [id] : [])
      } catch ServiceError.missing {  // a service from before this. The button says it has to be updated
      } catch { return Failure.login(error, place) }
      (numbers["\(place.rawValue) app"], secrets[place]) = (id, text)
    }
    return nil
  }
}
