import AppKit
import ReelStudioCore
import SwiftUI

/// The visit to Meta's page, from the button until the account is connected. Kept while the user looks at other pages.
@MainActor @Observable
final class MetaLogin {
  /// Meta's "Login URL" for Instagram, and the app's number for a page.
  var typed: [Platform: String] = [:]
  var secrets: [Platform: String] = [:]
  /// The page is on another app than Instagram's. nil: not said, so as it was connected before.
  var hasOwnApp: Bool?
  /// How many steps are done, by the way and the service: another address has to be pasted again.
  var progress = UserDefaults.standard.dictionary(forKey: "connect.progress") as? [String: Int] ?? [:] {
    didSet { UserDefaults.standard.set(progress, forKey: "connect.progress") }
  }
  private(set) var waiting: Platform?
  private(set) var choices: [FacebookPage] = []
  private(set) var failure: (place: Platform, text: String)?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private let open: @MainActor (URL) -> Void
  @ObservationIgnored private let pause: @Sendable () async throws -> Void

  init(
    open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
    pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }
  ) { (self.open, self.pause) = (open, pause) }

  /// Until it is over, or the user has to choose.
  func settle() async { await task?.value }

  func cancel() {
    task?.cancel()
    (waiting, choices) = (nil, [])
  }

  /// The user's own no: a yes given later on the page that is still open must not count.
  func cancel(_ model: AppModel, _ store: ReelStore) {
    cancel()
    task = Task { try? await model.replies.service(store)?.endLogin() }
  }

  /// `app`: nil when the service has it from the last time.
  func start(_ place: Platform, app: MetaApp?, _ model: AppModel, _ store: ReelStore, onDone: @escaping () -> Void = {}) {
    cancel()
    (failure, waiting) = (nil, place)
    task = Task {
      await run(place, model, store, onDone) { service in
        open(try await service.beginLogin(place, app: app))
        while true {
          try await pause()
          // A minute without the network is not an answer.
          guard let visit = try? await service.login() else { continue }
          guard visit.place == nil || visit.place == place.rawValue else { throw ServiceError.refused("cancelled") }  // begun again from elsewhere
          switch visit.state {
          case .waiting: continue
          case .done: return true
          case .choose:
            choices = visit.choices
            return false
          case .failed: throw ServiceError.refused(visit.error ?? "")
          case .none: throw ServiceError.refused("cancelled")
          }
        }
      }
    }
  }

  func choose(_ page: FacebookPage, _ model: AppModel, _ store: ReelStore, onDone: @escaping () -> Void = {}) {
    guard let place = waiting else { return }
    choices = []
    task = Task {
      await run(place, model, store, onDone) { service in
        try await service.chooseLogin(page.id)
        return true
      }
    }
  }

  /// `work` returns whether it is over.
  private func run(
    _ place: Platform, _ model: AppModel, _ store: ReelStore, _ onDone: () -> Void, _ work: (ReplyService) async throws -> Bool
  ) async {
    do {
      guard let service = try await model.replies.service(store) else { throw ServiceError.notOurs }
      guard try await work(service) else { return }  // the user chooses
      secrets[place] = nil
      await model.replies.refresh(in: store)
      await model.publisher.look(in: store)
      await model.noteSetup()
      onDone()
    } catch {
      if Task.isCancelled { return }
      failure = (place, Failure.login(error, place))
    }
    if !Task.isCancelled { waiting = nil }
  }
}

extension Failure {
  static func login(_ error: any Error, _ place: Platform) -> String {
    switch error {
    case ServiceError.refused("cancelled"): "الموافقة ما كملتش. دوس «اربط» تاني، ووافق في الصفحة اللي هتفتح."
    case ServiceError.refused("no account"):
      place == .instagram ? "ماوصلناش أي حساب. ادخل بإنستجرام نفسه، واتأكد إن حسابك احترافي." : "ماوصلناش أي صفحة. جرّب تاني، وعلّم على صفحتك."
    case ServiceError.refused("incomplete"): "فيه بيانات ناقصة. راجع الخطوات من الأول."
    case ServiceError.refused("expired"), ServiceError.refused("refused"): "رفضت Meta الربط. اتأكد من المفتاح السري، ومن عنوان الرجوع، وجرّب تاني."
    case ServiceError.refused("short"): "المفتاح اللي وصلنا مؤقت. من Configurations اختار Never لمدة المفتاح، واربط تاني."
    case ServiceError.refused("unreachable"): "\(place.title) مش بيرد دلوقتي. جرّب تاني بعد دقيقة."
    case ServiceError.refused: "الربط ما كملش. دوس «اربط» تاني."
    case ServiceError.missing: "خدمتك أقدم من الربط بزرار. حدّثها الأول."
    default: setup(error)
    }
  }
}

/// What is done once at Meta, and then the button.
struct ConnectSteps: View {
  let model: AppModel
  let store: ReelStore
  let place: Platform
  var onCancel: (() -> Void)?
  var onDone: () -> Void = {}
  @State private var isOpen = 0

  private var login: MetaLogin { model.metaLogin }
  private var known: String? { model.replies.apps[place] }
  /// The page can be on Instagram's app, when there is one.
  private var instagrams: String? { place == .facebook && !hasOwnApp ? model.replies.instagramApp : nil }
  private var hasOwnApp: Bool { login.hasOwnApp ?? (known != nil && known != model.replies.instagramApp) }
  /// Something was written, so what the service has is not what is meant.
  private var isTyped: Bool { instagrams == nil && !((login.typed[place] ?? "") + (login.secrets[place] ?? "")).allSatisfy(\.isWhitespace) }
  private var isReady: Bool { app != nil || known != nil && !isTyped }
  /// Kept: Meta's pages are in another window, and the way back can take a day.
  private var way: String { "\(place.rawValue) \(instagrams != nil) \(model.replies.forMeta?.connected ?? "")" }
  private var done: Int { login.progress[way] ?? 0 }
  private var app: MetaApp? {
    let (typed, secret) = (login.typed[place] ?? "", login.secrets[place] ?? "")
    if let instagrams { return MetaApp(appId: instagrams) }
    guard !secret.allSatisfy(\.isWhitespace) else { return nil }
    if place == .instagram { return MetaApp(loginLink: typed).map { MetaApp(appId: $0.appId, appSecret: secret, configId: $0.configId) } }
    return MetaApp.isNumber(typed) ? MetaApp(appId: typed, appSecret: secret) : nil
  }

  private struct Step: Identifiable {
    let id: String
    let title, detail: String
    let lines: [String]
    var copies: [(title: String, value: String, isSecret: Bool)] = []
    /// What is typed here.
    var link = false, secret = false
    var page: (title: String, url: URL)?
  }

  var body: some View {
    let steps = steps
    VStack(alignment: .leading, spacing: 0) {
      if place == .facebook, model.replies.instagramApp != nil {
        HStack(spacing: 12) {
          Text("التطبيق عند Meta:").font(.plex(13)).foregroundStyle(.token(.muted))
          Choices(options: [false, true], choice: Binding(get: { hasOwnApp }, set: { login.hasOwnApp = $0 }), title: { $0 ? "تطبيق تاني" : "نفس تطبيق إنستجرام" }, isSmall: true)
        }
        .padding(.vertical, 8).onChange(of: hasOwnApp) { isOpen = done }
      }
      ForEach(Array(steps.enumerated()), id: \.element.id) { n, step in row(step, n, of: steps.count) }
      ConnectStatus(model: model, store: store, place: place, onDone: onDone).padding(.top, 8)
      HStack(spacing: 12) {
        if login.waiting != place {
          Button("اربط \(place.title)") { login.start(place, app: app, model, store, onDone: onDone) }.buttonStyle(PrimaryButton())
            .disabled(!isReady)
        }
        if let onCancel { Button("إلغاء") { login.cancel(model, store); onCancel() }.buttonStyle(QuietButton()) }
      }
      .padding(.top, 12)
      if !isReady { Note(place == .instagram ? "الزرار بيفتح لما تلصق رابط الدخول والمفتاح السري." : "الزرار بيفتح لما تكتب رقم التطبيق ومفتاحه السري.").padding(.top, 6) }
    }
    .onAppear { isOpen = min(done, steps.count) }
  }

  private func row(_ step: Step, _ n: Int, of count: Int) -> some View {
    let (isShown, isDone) = (isOpen == n, n < done)
    return VStack(alignment: .leading, spacing: 0) {
      Button {
        isOpen = isShown ? count : n
      } label: {
        HStack(spacing: 12) {
          Text("\(n + 1)").font(.plex(15, .semibold)).frame(width: 32, height: 32)
            .foregroundStyle(.token(isDone ? .goodInk : .fg)).background(.token(isDone ? .good : .fill), in: .circle)
          VStack(alignment: .leading, spacing: 0) {
            Text(step.title).font(.plex(15, isShown ? .semibold : .regular))
            Text(step.detail).font(.plex(13)).foregroundStyle(.token(.muted))
          }
          Spacer(minLength: 0)
          if isDone { IconView(.check, size: 20).foregroundStyle(.token(.goodInk)) }
        }
        .frame(minHeight: 58).contentShape(.rect)
      }
      .buttonStyle(.bare(12)).accessibilityValue("\(isDone ? "خلصت، " : "")\(isShown ? "مفتوحة" : "مقفولة")")
      if isShown {
        VStack(alignment: .leading, spacing: 10) {
          Steps(step.lines)
          ForEach(step.copies, id: \.title) { CopyRow(title: $0.title, value: $0.value, isSecret: $0.isSecret) }
          if step.link { typedLink }
          if step.secret {
            SecretField(title: "المفتاح السري (App secret)", text: field(\.secrets))
            Note("بيتحفظ مشفّر في خدمتك انت. مش بيوصل لحد تاني.")
          }
          HStack(spacing: 12) {
            if let page = step.page { Button(page.title) { NSWorkspace.shared.open(page.url) }.buttonStyle(QuietButton()) }
            Button("خلصت") { (login.progress[way], isOpen) = (max(done, n + 1), n + 1) }.buttonStyle(QuietButton()).accessibilityLabel("خلصت: \(step.title)")
          }
        }
        .padding(.leading, 44).padding(.bottom, 16)
      }
      Rectangle().fill(.token(.border)).frame(height: 1)
    }
  }

  @ViewBuilder private var typedLink: some View {
    let text = login.typed[place] ?? ""
    LabeledField(title: place == .instagram ? "رابط الدخول (Login URL)" : "رقم التطبيق (App ID)", text: field(\.typed), isLatin: true)
    if !text.allSatisfy(\.isWhitespace), place == .instagram ? MetaApp(loginLink: text) == nil : !MetaApp.isNumber(text) {
      WarningRow(text: place == .instagram ? "ده مش رابط الدخول. انسخه كامل من زرار النسخ اللي جنب Login URL." : "رقم التطبيق أرقام بس.")
    }
  }

  private func field(_ path: ReferenceWritableKeyPath<MetaLogin, [Platform: String]>) -> Binding<String> {
    Binding(get: { login[keyPath: path][place] ?? "" }, set: { login[keyPath: path][place] = $0 })
  }

  // MARK: Meta's own names, as its pages showed them on 2026-12-29. No line starts with a Latin word.

  private var steps: [Step] {
    let forMeta = model.replies.forMeta
    let typed = login.typed[place] ?? ""
    let id = instagrams ?? (place == .instagram ? MetaApp(loginLink: typed)?.appId : MetaApp.isNumber(typed) ? typed : nil) ?? known
    return Self.steps(
      place, isShared: instagrams != nil, connected: forMeta?.connected ?? "",
      webhook: forMeta?.webhook ?? "", word: forMeta?.word ?? "", privacy: forMeta?.privacy ?? "", app: id)
  }

  private static func steps(
    _ place: Platform, isShared: Bool, connected: String, webhook: String, word: String, privacy: String, app: String?
  ) -> [Step] {
    let home = app.flatMap { URL(string: "https://developers.facebook.com/apps/\($0)/") } ?? SetupLinks.meta
    let basic = app.flatMap { URL(string: "https://developers.facebook.com/apps/\($0)/settings/basic/") } ?? SetupLinks.meta
    let back = (title: "عنوان الرجوع", value: connected, isSecret: false)
    let policy = (title: "عنوان سياسة الخصوصية", value: privacy, isSecret: false)
    let words = Self.words(place, isShared: isShared)
    func step(_ n: Int, _ id: String) -> Step { Step(id: id, title: words[n].title, detail: words[n].detail, lines: words[n].lines) }
    var all = words.indices.map { step($0, "\(place.rawValue)\(isShared)\($0)") }
    if place == .instagram {
      all[0].page = ("افتح صفحة Meta", SetupLinks.meta)
      (all[1].copies, all[1].link, all[1].page) = ([back], true, ("افتح تطبيقاتك", home))
      (all[2].copies, all[2].secret, all[2].page) = ([policy], true, ("افتح مكانه", basic))
      (all[3].copies, all[3].page) = ([("عنوان الإشعارات", webhook, false), ("كلمة التأكيد", word, true)], ("افتح تطبيقك", home))
      all[4].page = ("افتح تطبيقك", home)
    } else if isShared {
      all[0].page = ("افتح تطبيقك", home)
      (all[1].copies, all[1].page) = ([back], ("افتح تطبيقك", home))
    } else {
      all[0].page = ("افتح صفحة Meta", SetupLinks.meta)
      (all[1].copies, all[1].link, all[1].secret, all[1].page) = ([policy], true, true, ("افتح مكانهم", basic))
      (all[2].copies, all[2].page) = ([back], ("افتح تطبيقك", home))
      all[3].page = ("افتح تطبيقك", home)
    }
    return all
  }

  static func words(_ place: Platform, isShared: Bool) -> [(title: String, detail: String, lines: [String])] {
    let publish = "افتح Publish ودوس زرار Publish، لحد ما يتكتب جنبها Published. من غير النشر محدش غيرك هيشوف ريلزك على فيسبوك."
    let pages = "دوس Customize قدام Manage everything on your Page، ودوس Add قدام: pages_manage_posts وpages_read_engagement وpages_manage_engagement وpages_read_user_content وread_insights."
    let messages = "دوس Customize قدام Engage with customers on Messenger from Meta، ودوس Add قدام: pages_messaging وpages_manage_metadata."
    let back = "من القايمة افتح Facebook Login for Business، وبعدها Settings. الصق عنوان الرجوع في Valid OAuth Redirect URIs، ودوس Save changes."
    if place == .instagram {
      return [
        ("اعمل تطبيقك عند Meta", "مجاني، ومرة واحدة بس", [
          "افتح صفحة Meta بحساب فيسبوك بتاعك، ودوس Create App، واختار Manage messaging & content on Instagram.",
          "لما يطلب Business portfolio، اختار بتاعك، أو اعمل واحد جديد باسمك. مجاني.",
        ]),
        ("جهّز صفحة الموافقة", "هنا بتختار الصلاحيات، مرة واحدة", [
          "افتح API setup with Unified login، ومن Configure your app دوس Create new configuration.",
          "اختار System-user access token، وNever، وInstagram accounts، والصلاحيات دي: instagram_basic وinstagram_content_publish وinstagram_manage_comments وinstagram_manage_messages وinstagram_manage_insights.",
          "الصق عنوان الرجوع في Redirect URL ودوس Save. بعدها انسخ Login URL، والصقه هنا.",
        ]),
        ("هات المفتاح السري", "من نفس الصفحة اللي فيها سياسة الخصوصية", [
          "من App settings افتح Basic. الصق عنوان سياسة الخصوصية ودوس Save changes.",
          "دوس Show قدام App secret، وانسخه هنا.",
        ]),
        ("وصّل الإشعارات", "عشان الرد يوصل في ثواني", [
          "ارجع لـ API setup with Unified login، وافتح Configure webhooks. الصق العنوان وكلمة التأكيد، ودوس Verify and save.",
          "افتح الاشتراك في comments وmessages وmessaging_postbacks.",
        ]),
        ("ضيف حسابك وانشر التطبيق", "آخر خطوة قبل الزرار", [
          "من App roles دوس Add People، واختار Instagram Tester، واكتب اسم حسابك. بعدها اقبل الدعوة من إنستجرام في المتصفح: الإعدادات، وبعدها التطبيقات ومواقع الويب، وبعدها دعوات المختبرين.",
          publish,
        ]),
      ]
    }
    if isShared {
      return [
        ("ضيف فيسبوك لتطبيقك", "التطبيق موجود خلاص", [
          "من Use cases دوس Add use cases، واختار Manage everything on your Page وEngage with customers on Messenger from Meta، واحفظ.", pages, messages,
        ]),
        ("الصق عنوان الرجوع", "عشان الموافقة ترجع لتطبيقك", [back]),
      ]
    }
    return [
      ("اعمل تطبيق لصفحتك عند Meta", "مجاني، ومرة واحدة بس", [
        "افتح صفحة Meta بحساب فيسبوك اللي بيدير صفحتك، ودوس Create App، واختار Manage everything on your Page وEngage with customers on Messenger from Meta.", pages, messages,
      ]),
      ("هات رقم التطبيق ومفتاحه السري", "الاتنين في صفحة واحدة", [
        "من App settings افتح Basic. الصق عنوان سياسة الخصوصية ودوس Save changes.", "انسخ App ID هنا. بعدها دوس Show قدام App secret، وانسخه هنا.",
      ]),
      ("الصق عنوان الرجوع", "عشان الموافقة ترجع لتطبيقك", [back]),
      ("انشر التطبيق", "من غيرها محدش غيرك هيشوف ريلزك", [publish]),
    ]
  }
}

/// What the button is doing now.
struct ConnectStatus: View {
  let model: AppModel
  let store: ReelStore
  let place: Platform
  var onDone: () -> Void = {}

  var body: some View {
    let login = model.metaLogin
    VStack(alignment: .leading, spacing: 10) {
      if login.waiting == place {
        if login.choices.isEmpty {
          HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("وافق في الصفحة اللي فتحت في المتصفح، وارجع هنا.").font(.plex(15))
            Button("إلغاء") { login.cancel(model, store) }.buttonStyle(QuietButton())
          }
        } else {
          Text(place == .instagram ? "اختار الحساب:" : "اختار الصفحة اللي الريلز هتنزل عليها:").font(.plex(15))
          ForEach(login.choices) { page in Button(page.name) { login.choose(page, model, store, onDone: onDone) }.buttonStyle(QuietButton()) }
        }
      }
      if let failure = login.failure, failure.place == place { WarningRow(text: failure.text, isBad: true) }
    }
  }
}
