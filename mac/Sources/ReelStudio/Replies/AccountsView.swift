import AppKit
import ReelStudioCore
import SwiftUI

/// One platform on the accounts page. Always there: what is not connected yet is what people come for.
struct AccountLine: Equatable {
  enum State { case on, off, broken, waiting, byHand }
  let platform: Platform
  let detail: String
  let state: State

  var badge: Badge {
    switch state {
    case .on: Badge(text: "مربوط", icon: .check, ground: .good, ink: .goodInk)
    case .off: Badge(text: "مش مربوط", icon: .link, ground: .fill, ink: .muted)
    case .broken: Badge(text: "محتاج حل", icon: .alert, ground: .bad, ink: .badInk)
    case .waiting: Badge(text: "لحظة", icon: .clock, ground: .fill, ink: .muted)
    case .byHand: Badge(text: "بإيدك", icon: .info, ground: .info, ink: .infoInk)
    }
  }

  static func all(_ replies: Replies.State, page: Publisher.Page?, pageName: String? = nil, channel: String?, isChannelExpired: Bool = false) -> [AccountLine] {
    let purpose = "الريلز بتنزل في ميعادها، والكومنتات بيترد عليها بالملف."
    let instagram: (String, State) =
      switch replies {
      case .loading: ("بنشوف حالته.", .waiting)
      case .notInstalled, .notConnected: (purpose, .off)
      case .working(let status): (status.username.map { "بننشر ونرد على @\($0)." } ?? purpose, .on)
      case .unconfirmed: ("مربوط، بس زرار الملف لسه مش مؤكد. شوف «فحص الحالة» تحت.", .on)
      case .stopped(.expired): ("الربط انتهى. اربطه تاني.", .broken)
      case .stopped(.permission): ("ناقصه صلاحية عند Meta. اربطه تاني بعد ما تفعّلها.", .broken)
      case .stopped(.wrongSecret): ("المفتاح السري مش مظبوط. اربطه تاني.", .broken)
      case .stopped(.notOurs), .stopped(.keys): ("شغّل خدمتك تاني الأول.", .broken)
      case .stopped(.silent), .stopped(.broken), .stopped(.notUpdated): ("مربوط، والمشكلة في خدمتك. شوف «فحص الحالة» تحت.", .on)
      case .stopped: ("مربوط، وفيه مشكلة. شوف «فحص الحالة» تحت.", .broken)
      case .unknown: ("مش قادرين نتأكد من غير نت.", .waiting)
      }
    let needsService = [.notInstalled, .stopped(.notOurs), .stopped(.keys)].contains(replies)
    let facebook: (String, State) =
      switch page {
      case _ where replies == .notInstalled: ("الريلز بتنزل على صفحتك مع إنستجرام. اختياري.", .off)
      case _ where needsService: ("شغّل خدمتك تاني الأول.", .off)
      case nil: replies == .loading ? ("بنشوف حالته.", .waiting) : ("مش قادرين نتأكد دلوقتي.", .waiting)
      case Publisher.Page.none?: ("الريلز بتنزل على صفحتك مع إنستجرام. اختياري.", .off)
      case .on?: (pageName.map { "الريلز بتنزل على صفحة «\($0)»." } ?? "الريلز بتنزل على صفحتك.", .on)
      case .expired?: ("الربط انتهى، فالريلز مش هتنزل. اربطها تاني.", .broken)
      }
    return [
      AccountLine(platform: .instagram, detail: instagram.0, state: instagram.1),
      AccountLine(platform: .facebook, detail: facebook.0, state: facebook.1),
      AccountLine(
        platform: .youtube, detail: isChannelExpired ? "الربط انتهى، فالريلز مش هتنزل. اربطه تاني." : channel.map { "الريلز بتنزل Shorts على قناة \($0)." } ?? "الريلز بتنزل Shorts على قناتك. اختياري.",
        state: isChannelExpired ? .broken : channel == nil ? .off : .on),
      AccountLine(platform: .tiktok, detail: "مش محتاج ربط. التطبيق بيجهّز الفيديو والكابشن، وانت تنزّله.", state: .byHand),
    ]
  }
}

extension Platform {
  var icon: Icon {
    switch self {
    case .instagram: .instagram
    case .facebook: .facebook
    case .youtube: .youtube
    case .tiktok: .tiktok
    }
  }
}

/// Where the reels go: every platform, how it is, and its button.
struct AccountsView: View {
  let model: AppModel
  let store: ReelStore
  @State private var isWorking = false
  @State private var open: Form?
  /// Whose button opened the service's form, so it shows there. nil: its own.
  @State private var serviceFor: Platform?
  @State private var dropping: Platform?
  @State private var failure: String?

  private enum Form { case service, instagram, signals, facebook, pageSignals, youtube }
  private var replies: Replies { model.replies }
  private var needsService: Bool { [.notInstalled, .stopped(.keys), .stopped(.notOurs)].contains(replies.state) }

  var body: some View {
    PageHeader(Screen.accounts.title, "اربط الأماكن اللي الريلز هتنزل عليها. الربط بيتعمل مرة واحدة، والمفاتيح بتفضل عندك انت.")
    SetupCard(model: model)
    if let failure { WarningRow(text: failure, isBad: true) }
    Card("منصاتك", .link) {
      ForEach(AccountLine.all(replies.state, page: model.publisher.facebook, pageName: model.publisher.facebookName, channel: model.publisher.channel,
        isChannelExpired: model.publisher.youTubeProblems.values.contains { [.youTubeExpired, .youTubeUnseen].contains($0) }), id: \.platform) { line in
        if line.platform != .instagram { Rectangle().fill(.token(.border)).frame(height: 1) }
        row(line.platform.icon, line.platform.title, line.detail, line.badge) { actions(line) }
        form(line.platform)
        if line.platform == .instagram, model.needsSignals, open != .instagram { signals(.instagram) }
        if line.platform == .facebook, model.needsPageSignals, open != .facebook { signals(.facebook) }
      }
    }
    .disabled(isWorking)
    Card("خدمتك المجانية", .cloud) {
      row(nil, "بتنشر وبترد وجهازك مقفول", "على حسابك انت في Cloudflare، ومن غير فلوس.", serviceBadge) {
        if open != .service { Button(needsService ? "شغّلها" : "شغّلها تاني") { Task { needsService ? await model.open(.install) : toggle(.service) } }.buttonStyle(QuietButton()) }
      }
      if open == .service && serviceFor == nil { ServiceForm(model: model, store: store, onCancel: { open = nil }) { open = nil } }
    }
    // Before that there is nothing to check, and it would only say "unknown".
    if ![.notInstalled, .loading].contains(replies.state) { HealthCard(model: model) }
    Color.clear.frame(height: 0)
      .onChange(of: model.wantedForm, initial: true) {
        guard let wanted = model.wantedForm else { return }
        serviceFor = nil
        open = switch wanted { case .install: .service; case .connect: .instagram; case .signals: .signals; case .facebook: .facebook; case .pageSignals: .pageSignals }
        if wanted == .connect, replies.state == .stopped(.wrongSecret) { model.metaLogin.goBack(to: .secret, .instagram) }
        model.wantedForm = nil
      }
      .onChange(of: model.needsPageSignals) { if !model.needsPageSignals, open == .pageSignals { open = nil } }
      .confirmationDialog(
        "تفصل \(dropping?.title ?? "")؟", isPresented: Binding(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), presenting: dropping
      ) { platform in
        Button("افصل", role: .destructive) { drop(platform) }
      } message: { platform in
        Text(Self.warning(platform))
      }
  }

  private static func warning(_ platform: Platform) -> String {
    switch platform {
    case .instagram: "الردود هتقف، والريلز المجدولة على إنستجرام مش هتنزل، لحد ما تربطه تاني. الكلمات والسجل مش هيتمسحوا."
    case .youtube: "اللي اترفع خلاص هينزل في ميعاده من يوتيوب نفسه، ومش هينفع تلغيه من هنا بعد الفصل. اللي لسه ما اترفعش مش هينزل."
    default: "الريلز المجدولة على \(platform.title) مش هتنزل لحد ما تربطها تاني."
    }
  }

  private var serviceBadge: Badge {
    let line = HealthLine.all(replies.state, page: nil)[0]
    return replies.state == .notInstalled ? Badge(text: "لسه ما اتشغلتش", icon: .clock, ground: .fill, ink: .muted) : line.badge
  }

  @ViewBuilder private func actions(_ line: AccountLine) -> some View {
    switch line.state {
    case .off:
      // The others come after it, and can wait.
      let button = Button("اربط") { connect(line.platform) }.accessibilityLabel("اربط \(line.platform.title)")
      if line.platform == .instagram { button.buttonStyle(PrimaryButton()) } else { button.buttonStyle(QuietButton()) }
    case .on, .broken:
      if !(needsService && line.platform != .youtube) { Button("افصل") { dropping = line.platform }.buttonStyle(QuietButton()).accessibilityLabel("افصل \(line.platform.title)") }
      Button("اربطه تاني") { connect(line.platform) }.buttonStyle(QuietButton()).accessibilityLabel("اربط \(line.platform.title) تاني")
    case .waiting, .byHand: EmptyView()
    }
  }

  /// The first time goes through the guide, which starts with what Instagram and Facebook need first.
  private func connect(_ platform: Platform) {
    if platform == .youtube { return toggle(.youtube) }
    if needsService || (platform == .instagram && !model.setup.done.contains(.instagram)) {
      if [.account, .service].contains(model.setup.current) || !needsService {
        Task { await model.show(.setup) }
        return
      }
      let isOpen = open == .service && serviceFor == platform
      (open, serviceFor) = isOpen ? (nil, nil) : (.service, platform)
    } else if model.metaLogin.isKnown(model.metaLogin.guide(platform, apps: replies.apps, instagrams: replies.instagramApp), apps: replies.apps, instagrams: replies.instagramApp), model.metaLogin.failure?.place != platform {  // after a no, the steps say what to look at
      model.metaLogin.start(platform, app: nil, model, store)
    } else {
      toggle(platform == .instagram ? .instagram : .facebook)
    }
  }

  @ViewBuilder private func signals(_ platform: Platform) -> some View {
    let form = platform == .instagram ? Form.signals : .pageSignals
    if open == form {
      ConnectGuide(model: model, store: store, place: platform, isReplies: true, onCancel: { open = nil }) { open = nil }
    } else {
      HStack(spacing: 14) {
        VStack(alignment: .leading, spacing: 0) {
          Text(platform == .instagram ? "شغّل الردود التلقائية" : "شغّل ردود فيسبوك").font(.plex(15, .semibold))
          Text(platform == .instagram ? "كام خطوة كمان، وقت ما تحب. النشر شغال من غيرهم." : "4 شاشات وتجربة. النشر شغال من غيرها.").font(.plex(13)).foregroundStyle(.token(.muted))
        }
        .accessibilityElement(children: .combine)
        Spacer(minLength: 0)
        Button("شغّلها") { Task { platform == .instagram ? toggle(.signals) : await model.open(.pageSignals) } }.buttonStyle(PrimaryButton())
      }
      .padding(.vertical, 8)
    }
  }

  private func toggle(_ form: Form) { (open, serviceFor) = (open == form ? nil : form, nil) }

  @ViewBuilder private func form(_ platform: Platform) -> some View {
    switch platform {
    case _ where open == .service && serviceFor == platform:
      ServiceForm(model: model, store: store, onCancel: { open = nil }) { open = nil }
    case .instagram where open == .instagram && replies.forMeta != nil, .facebook where open == .facebook && replies.forMeta != nil:
      ConnectGuide(model: model, store: store, place: platform, onCancel: { open = nil }) { open = nil }
    case .instagram, .facebook: ConnectStatus(model: model, store: store, place: platform)
    case .youtube where open == .youtube: YouTubeForm(model: model, store: store) { if open == .youtube { open = nil } }
    default: EmptyView()
    }
  }

  private func drop(_ platform: Platform) {
    attempt {
      switch platform {
      case .instagram: try await replies.disconnect(in: store)
      case .facebook: try await model.publisher.disconnectFacebook(in: store)
      case .youtube:
        try model.publisher.disconnectYouTube()
        await replies.refresh(in: store)  // the service has the key too, when it answers there
      case .tiktok: break
      }
    }
  }

  private func row(_ icon: Icon?, _ title: String, _ detail: String, _ badge: Badge, @ViewBuilder actions: () -> some View) -> some View {
    HStack(spacing: 14) {
      if let icon { IconView(icon).frame(width: 46, height: 46).background(.token(.fill), in: .rect(cornerRadius: 14)) }
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.plex(15, .semibold))
        Text(detail).font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityElement(children: .combine)
      Spacer(minLength: 0)
      badge
      actions()
    }
    .frame(minHeight: 64)
  }

  private func attempt(_ work: @escaping () async throws -> Void) {
    Task {
      (failure, isWorking) = (nil, true)
      do { try await work() } catch { failure = Failure.setup(error) }
      isWorking = false
    }
  }
}

/// A key: never shown, and read left to right.
struct SecretField: View {
  let title: String
  @Binding var text: String
  @FocusState private var isFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.plex(13)).foregroundStyle(.token(.muted)).accessibilityHidden(true)
      SecureField("", text: $text)
        .textFieldStyle(.plain).focused($isFocused).accessibilityLabel(title)
        .font(.plex(15)).foregroundStyle(.token(.fg))
        .padding(.horizontal, 14).frame(minHeight: 46)
        .background(.token(.fill), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
        .focusMark(isFocused, radius: 14)
    }
  }
}
