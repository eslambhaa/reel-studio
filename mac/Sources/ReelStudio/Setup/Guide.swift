import Foundation
import ReelStudioCore

/// What has to be done at Meta, one press on each screen. The picture shows where.
enum Guide: String, CaseIterable {
  case instagram, replies
  /// The page on Instagram's app, and on one of its own.
  case shared, facebook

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
  enum Page { case creation, basic, roles, invites, login, useCases, back, publish }
  enum Copy { case connected, webhook, word, privacy }
  enum End: Equatable { case done(String), address, secret, link }

  /// Each opens at the very place, so nothing is looked for in Meta's menus. Seen on 2026-12-29.
  static func url(_ page: Page, app: String?) -> URL {
    let path: String
    switch page {
    case .invites: return URL(string: "https://www.instagram.com/accounts/manage_access/")!
    case .creation: return URL(string: "https://developers.facebook.com/apps/creation/")!
    case .basic: path = "settings/basic/"
    case .roles: path = "roles/roles/"
    case .login: path = "use_cases/customize/Unified-Login-API-Setup/?use_case_enum=INSTAGRAM_BUSINESS"
    case .useCases: path = "use_cases/"
    case .back: path = "business-login/settings/"
    case .publish: path = "go_live/"
    }
    return app.flatMap { MetaApp.isNumber($0) ? URL(string: "https://developers.facebook.com/apps/\($0)/\(path)") : nil } ?? SetupLinks.meta
  }

  /// No line starts with a Latin word: it would be laid out backwards.
  var screens: [Screen] {
    let name = Screen(id: "name", title: "اكتب أي اسم، ودوس الزرار الأزرق", detail: "الاسم ليك انت بس. لو طلب Business portfolio، اختار بتاعك، أو اعمل واحد باسمك. مجاني.")
    let address = Screen(id: "address", title: "انسخ العنوان اللي فوق في المتصفح", detail: "منه هنعرف تطبيقك، ونفتحلك كل صفحة بعد كده على طول.", end: .address)
    let secret = Screen(id: "secret", title: "دوس Show، وانسخ اللي هيظهر", detail: "ده مفتاحك السري. بيتحفظ مشفّر في خدمتك انت، وماتبعتوش لحد.", page: .basic, end: .secret)
    let back = Screen(id: "back", title: "الصق العنوان هنا، ودوس Save changes", detail: "الخانة اسمها Valid OAuth Redirect URIs. العنوان بيتنسخ لوحده.", page: .back, copy: .connected, end: .done("حفظته"))
    let publish = Screen(id: "publish", title: "دوس Publish", detail: "آخر حاجة هناك. من غيرها الناس مش هتشوف ولا هيوصلها حاجة.", page: .publish, end: .done("نشرته"))
    let permissions = [
      Screen(id: "page", title: "دوس Add قدام الصلاحيات دي", detail: "افتح Manage everything on your Page من زرار Customize.", page: .useCases, end: .done("ضفتها"),
        names: ["pages_manage_posts", "pages_read_engagement", "pages_manage_engagement", "pages_read_user_content", "read_insights"]),
      Screen(id: "messages", title: "وقدام الاتنين دول كمان", detail: "افتح Engage with customers on Messenger from Meta من زرار Customize.", page: .useCases, end: .done("ضفتهم"),
        names: ["pages_messaging", "pages_manage_metadata"]),
    ]
    switch self {
    case .instagram:
      return [
        Screen(id: "create", title: "دوس على مربع إنستجرام", detail: "اسمه Manage messaging & content on Instagram. وبعده الزرار الأزرق اللي تحت.", page: .creation),
        name, address, secret,
        Screen(id: "invite", title: "دوس Add People، وضيف حسابك", detail: "اختار Instagram Tester، واكتب اسم حسابك على إنستجرام.", page: .roles, end: .done("ضفته")),
        Screen(id: "accept", title: "اقبل الدعوة من إنستجرام", detail: "افتح دعوات المختبرين (Tester invites)، ودوس Accept.", page: .invites, end: .done("قبلتها")),
        Screen(id: "choices", title: "خلّي اختياراتك زي الصورة", detail: "دوس Create new configuration. والعنوان بيتنسخ لوحده، الصقه في Redirect URL ودوس Save.", page: .login, copy: .connected, end: .done("حفظتها"),
          names: ["System-user access token", "Never", "Instagram accounts", "instagram_basic", "instagram_content_publish", "instagram_manage_comments", "instagram_manage_messages", "instagram_manage_insights"]),
        Screen(id: "link", title: "دوس زرار النسخ ده", detail: "اللي جنب Login URL. آخر حاجة هتنسخها من هناك.", end: .link),
      ]
    case .replies:
      return [
        Screen(id: "webhook", title: "الصق العنوان في أول خانة", detail: "افتح Configure webhooks. العنوان بيتنسخ لوحده.", page: .login, copy: .webhook, end: .done("لصقته")),
        Screen(id: "word", title: "الصق كلمة التأكيد في اللي تحتها", detail: "وبعدها دوس Verify and save.", copy: .word, end: .done("حفظتهم")),
        Screen(id: "fields", title: "افتح التلاتة دول", detail: "من نفس الصفحة، زرار الاشتراك قدام كل واحد.", end: .done("فتحتهم"), names: ["comments", "messages", "messaging_postbacks"]),
        publish,
      ]
    case .shared:
      return [
        Screen(id: "add", title: "ضيف الاتنين دول لتطبيقك", detail: "دوس Add use cases، واختارهم، واحفظ.", page: .useCases, end: .done("ضفتهم"),
          names: ["Manage everything on your Page", "Engage with customers on Messenger from Meta"]),
      ] + permissions + [back, publish]
    case .facebook:
      return [
        Screen(id: "createpage", title: "اختار المربعين دول", detail: "وبعدهم الزرار الأزرق اللي تحت.", page: .creation, names: ["Manage everything on your Page", "Engage with customers on Messenger from Meta"]),
        name, address, secret,
      ] + permissions + [back, publish]
    }
  }
}

/// Where the user stands, and what they pasted.
extension MetaLogin {
  /// `connected`: the service's own address.
  func key(_ guide: Guide, _ connected: String) -> String { "\(guide.rawValue) \(connected)" }

  /// The first thing that is missing, and else the first that is not done. After the last: only the button is left.
  /// `known`: the service has the app from the last time, so nothing is.
  func at(_ guide: Guide, _ connected: String, known: Bool) -> Int {
    let screens = guide.screens
    if let shown = shown[guide] { return min(max(shown, 0), screens.count) }
    if known { return screens.count }
    let done = min(done[key(guide, connected)] ?? 0, screens.count)
    return screens[..<done].firstIndex { !has($0.end, guide.place) } ?? done
  }

  private func has(_ end: Guide.End, _ place: Platform) -> Bool {
    switch end {
    case .done: true
    case .address: numbers["\(place.rawValue) app"] != nil
    case .secret: secrets[place]?.isEmpty == false
    case .link: numbers["\(place.rawValue) config"] != nil
    }
  }

  func finish(_ index: Int, of guide: Guide, _ connected: String) {
    done[key(guide, connected)] = max(done[key(guide, connected)] ?? 0, index + 1)
    shown[guide] = nil
  }

  /// nil: what the service has. It has the configuration of an app it knows, too.
  func app(_ place: Platform, known: String?) -> MetaApp? {
    guard let id = numbers["\(place.rawValue) app"], let secret = secrets[place], !secret.isEmpty else { return nil }
    let config = place == .instagram ? numbers["\(place.rawValue) config"] : nil
    return place == .instagram && config == nil && id != known ? nil : MetaApp(appId: id, appSecret: secret, configId: config)
  }

  /// To where a refusal is put right.
  func goBack(to end: Guide.End, _ guide: Guide) { shown[guide] = guide.screens.firstIndex { $0.end == end } }

  /// Checked at once. nil: taken. `known`: the app the service has, when only the secret is typed again.
  func paste(_ text: String, for end: Guide.End, _ place: Platform, known: String?, _ service: ReplyService?) async -> String? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    switch end {
    case .done: break
    case .address:
      guard let id = MetaApp.number(inAddress: text) else { return "ده مش عنوان تطبيقك. افتح التطبيق عند Meta، وانسخ العنوان كله من فوق." }
      if numbers["\(place.rawValue) app"] != id { (secrets[place], numbers["\(place.rawValue) config"]) = (nil, nil) }
      numbers["\(place.rawValue) app"] = id
    case .link:
      guard let link = MetaApp(loginLink: text) else { return "ده مش الرابط. انسخه من زرار النسخ اللي جنب Login URL." }
      if let id = numbers["\(place.rawValue) app"] ?? known, id != link.appId { return "الرابط ده لتطبيق تاني غير اللي بدأت بيه." }
      (numbers["\(place.rawValue) app"], numbers["\(place.rawValue) config"]) = (link.appId, link.configId)
    case .secret:
      guard !text.isEmpty, text.count <= 200, !text.contains(where: \.isWhitespace), !text.contains("/") else { return "ده مش المفتاح السري. دوس Show، وانسخ اللي هيظهر بس." }
      guard let id = numbers["\(place.rawValue) app"] ?? known else { return "ارجع خطوة، والصق عنوان تطبيقك الأول." }
      do {
        let hasPrivacy = try await service?.tryApp(MetaApp(appId: id, appSecret: text)) ?? true
        withoutPrivacy = withoutPrivacy.filter { $0 != id } + (hasPrivacy ? [] : [id])
      } catch ServiceError.missing {  // a service from before this. The button says it has to be updated
      } catch { return Failure.login(error, place) }
      (numbers["\(place.rawValue) app"], secrets[place]) = (id, text)
    }
    return nil
  }
}
