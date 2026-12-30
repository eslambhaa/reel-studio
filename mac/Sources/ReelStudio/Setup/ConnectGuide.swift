import AppKit
import ReelStudioCore
import SwiftUI

/// One screen at a time: what to press, where it is, and a button that opens the place. Then Meta's own page.
struct ConnectGuide: View {
  let model: AppModel
  let store: ReelStore
  let place: Platform
  /// The signals, after Instagram is connected.
  var isReplies = false
  var isFloating = false
  var onCancel: (() -> Void)?
  var onDone: () -> Void = {}
  @State private var text = ""
  @State private var failure: String?
  @State private var isWorking = false
  @State private var isOldService = false

  private var login: MetaLogin { model.metaLogin }
  private var isPageReplies: Bool { isReplies && place == .facebook }
  /// The page may be on an app of its own.
  private var pageApp: String? { model.replies.apps[.facebook] ?? instagrams }
  private var connected: String {
    isPageReplies ? "\(model.replies.forMeta?.connected ?? "") \(pageApp ?? "")" : isReplies ? model.replies.signalsKey : model.replies.forMeta?.connected ?? ""
  }
  private var instagrams: String? { model.replies.instagramApp }
  private var guide: Guide { isPageReplies ? .pageReplies : isReplies ? .replies : login.guide(place, apps: model.replies.apps, instagrams: instagrams) }
  private var isShared: Bool { guide == .shared }
  private var isKnown: Bool { login.isKnown(guide, apps: model.replies.apps, instagrams: instagrams) }
  /// What the service has from the last time. Not Instagram's, for a page that moves to an app of its own.
  private var known: String? { guide == .facebook && login.hasOwnApp == true && model.replies.apps[.facebook] == instagrams ? nil : model.replies.apps[place] }
  private var number: String? { isPageReplies ? pageApp : isReplies || isShared ? instagrams : login.numbers["\(place.rawValue) app"] ?? known }
  private var at: Int { login.at(guide, connected, known: isKnown) }

  var body: some View {
    let (screens, at) = (guide.screens, at)
    VStack(alignment: .leading, spacing: 16) {
      if !isFloating, !isReplies, place == .facebook, instagrams != nil {
        HStack(spacing: 12) {
          Text("التطبيق عند Meta:").font(.plex(13)).foregroundStyle(.token(.muted))
          Choices(options: [false, true], choice: Binding(get: { !isShared }, set: { login.hasOwnApp = $0 }), title: { $0 ? "تطبيق تاني" : "نفس تطبيق إنستجرام" }, isSmall: true)
        }
      }
      stages(at, of: screens.count)
      Group {
        if at < screens.count { screen(screens[at], at) } else if isPageReplies { trial } else { last }
      }
      .id("\(guide.rawValue) \(at)").transition(.opacity)
      if !isReplies { ConnectStatus(model: model, store: store, place: place, onDone: finish) }
      if let onCancel, !isFloating {
        Button("إلغاء") {
          if !isReplies, login.waiting == place { login.cancel(model, store) }
          GuideWindow.shared.close()
          onCancel()
        }
        .buttonStyle(QuietButton())
      }
    }
    .selectionMotion(at)
    .onChange(of: at) { (text, failure, login.opened) = ("", nil, nil) }
    .onChange(of: model.replies.facebook) { if isPageReplies, !model.needsPageSignals, model.replies.facebook != .offline { finish() } }  // it works, or something else is in the way
  }

  private func stages(_ at: Int, of count: Int) -> some View {
    HStack(spacing: 8) {
      ForEach(Array(guide.stages(of: count).enumerated()), id: \.offset) { _, stage in
        let part = stage.count == 0 ? 0 : min(1, max(0, Double(at - stage.from) / Double(stage.count)))
        let isNow = at >= stage.from && (at < stage.from + stage.count || stage.count == 0)
        VStack(alignment: .leading, spacing: 6) {
          GeometryReader { space in
            Capsule().fill(.token(.fill)).overlay(alignment: .leading) { Capsule().fill(.token(.goodInk)).frame(width: space.size.width * part) }
          }
          .frame(height: 6)
          Text(stage.title).font(.plex(13, isNow ? .semibold : .regular)).foregroundStyle(.token(isNow ? .fg : .muted))
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(at < count ? "شاشة \(at + 1) من \(count)" : "خلصت التجهيز")
  }

  @ViewBuilder private func screen(_ screen: Guide.Screen, _ index: Int) -> some View {
    let isOpened = screen.page == nil && screen.copy == nil || login.opened == screen.id
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 2) {
        Text(screen.title).font(.plex(isFloating ? 18 : 22, .semibold)).accessibilityAddTraits(.isHeader)
        Text(screen.detail).font(.plex(15)).foregroundStyle(.token(.muted))
      }
      .fixedSize(horizontal: false, vertical: true)
      GuidePicture(id: screen.id, names: screen.names)
      if screen.id == "publish", let number, !login.withPrivacy.contains(number), let privacy = model.replies.forMeta?.privacy {
        CopyRow(title: "لو طلب سياسة الخصوصية", value: privacy)
      }
      if isOpened, let title = title(of: screen.end) { field(title, screen, index) }
      if let failure { WarningRow(text: failure, isBad: true) }
      HStack(spacing: 12) {
        if let page = screen.page {
          let label = screen.copy == nil ? "افتح الصفحة" : "انسخ وافتح الصفحة"
          if isOpened { Button(label) { open(screen, page) }.buttonStyle(QuietButton()) } else { Button(label) { open(screen, page) }.buttonStyle(PrimaryButton()) }
        } else if screen.copy != nil {
          if isOpened { Button("انسخ تاني") { copy(screen) }.buttonStyle(QuietButton()) } else { Button("انسخها") { copy(screen); login.opened = screen.id }.buttonStyle(PrimaryButton()) }
        }
        if isOpened, case .done(let title) = screen.end {
          Button(title) { login.finish(index, of: guide, connected) }.buttonStyle(PrimaryButton())
        }
        // Gone through again: what was pasted is still good.
        if login.shown[guide]?.walks == true, screen.end == .address || screen.end == .link || screen.end == .secret, isKnown || login.has(screen.end, place) {
          Button("سيبه زي ما هو") { login.finish(index, of: guide, connected) }.buttonStyle(QuietButton())
        }
        Spacer(minLength: 0)
        if index > 0 { Button("ارجع") { login.walk(from: index - 1, guide, connected) }.buttonStyle(QuietButton()) }
      }
    }
    .disabled(isWorking)
  }

  private func title(of end: Guide.End) -> String? {
    switch end {
    case .done: nil
    case .address: "الصق العنوان"
    case .secret: "الصق المفتاح السري"
    case .link: "الصق الرابط"
    }
  }

  private func field(_ title: String, _ screen: Guide.Screen, _ index: Int) -> some View {
    HStack(alignment: .bottom, spacing: 12) {
      Group {
        if screen.end == .secret { SecretField(title: title, text: $text) } else { LabeledField(title: title, text: $text, isLatin: true) }
      }
      .onSubmit { take(text, screen, index) }
      // Pasted, not typed: there is nothing else to press.
      .onChange(of: text) { old, new in if new.count > old.count + 8 { take(new, screen, index) } }
      if isWorking {
        ProgressView().controlSize(.small).frame(height: 46)
      } else {
        Button(text.isEmpty ? "الصق" : "كمّل") {
          if text.isEmpty { text = NSPasteboard.general.string(forType: .string) ?? "" }
          take(text, screen, index)
        }
        .buttonStyle(PrimaryButton())
      }
    }
  }

  private func take(_ pasted: String, _ screen: Guide.Screen, _ index: Int) {
    guard !isWorking, !pasted.allSatisfy(\.isWhitespace) else { return }
    isWorking = true
    Task {
      failure = await login.paste(pasted, for: screen.end, place, known: known, try? model.replies.service(store))
      isWorking = false
      if failure == nil { login.finish(index, of: guide, connected) } else { text = "" }
    }
  }

  private func copy(_ screen: Guide.Screen) {
    guard let forMeta = model.replies.forMeta, let what = screen.copy else { return }
    let value = switch what { case .connected: forMeta.connected; case .webhook: forMeta.webhook; case .word: forMeta.word; case .privacy: forMeta.privacy }
    NSPasteboard.general.clearContents()
    if what == .word { NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
    NSPasteboard.general.setString(value, forType: .string)
  }

  private func open(_ screen: Guide.Screen, _ page: Guide.Page) {
    copy(screen)
    login.opened = screen.id
    login.open(Guide.url(page, app: number))
    if !isFloating {
      GuideWindow.shared.show(ConnectGuide(model: model, store: store, place: place, isReplies: isReplies, isFloating: true, onDone: onDone))
    }
  }

  @ViewBuilder private var last: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 2) {
        Text(isReplies ? "خلصت. فاضل نشغّلها" : "خلصت التجهيز. فاضل موافقتك").font(.plex(isFloating ? 18 : 22, .semibold)).accessibilityAddTraits(.isHeader)
        Text(isReplies ? "بعدها جرّب بكومنت من حساب تاني." : "هتدخل بحسابك وتدوس موافقة، وترجع هنا تلاقيه مربوط.").font(.plex(15)).foregroundStyle(.token(.muted))
      }
      .fixedSize(horizontal: false, vertical: true)
      if let failure { WarningRow(text: failure, isBad: true) }
      HStack(spacing: 12) {
        if isReplies {
          if isOldService {
            Button("حدّث الخدمة") { Task { await model.open(.install) } }.buttonStyle(PrimaryButton())
          } else {
            Button("شغّل الردود") { listen() }.buttonStyle(PrimaryButton()).disabled(isWorking)
          }
        } else if login.waiting != place {
          Button("اربط \(place.title)") {
            login.start(place, app: isShared ? instagrams.map { MetaApp(appId: $0) } : login.app(place, known: known), model, store, onDone: finish)
          }
          .buttonStyle(PrimaryButton())
        }
        Spacer(minLength: 0)
        Button("ارجع") { login.walk(from: guide.screens.count - 1, guide, connected) }.buttonStyle(QuietButton())
      }
    }
  }

  /// Facebook is heard only when somebody writes, so the last thing is a comment. It closes by itself then.
  private var trial: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 2) {
        Text("جرّب بكومنت من حساب تاني").font(.plex(isFloating ? 18 : 22, .semibold)).accessibilityAddTraits(.isHeader)
        Text("اكتب كلمة أي ريل من صفحتك. أول ما توصل، الشاشة دي هتقفل لوحدها.").font(.plex(15)).foregroundStyle(.token(.muted))
      }
      .fixedSize(horizontal: false, vertical: true)
      if model.replies.facebook != .unheard, let text = model.replies.facebook.text { WarningRow(text: text) }
      HStack(spacing: 10) {
        ProgressView().controlSize(.small)
        Text("مستنيين أول كومنت").font(.plex(15)).foregroundStyle(.token(.muted))
      }
      .accessibilityElement(children: .combine)
      HStack(spacing: 12) {
        Button("افتح فيسبوك") { login.open(URL(string: "https://www.facebook.com/")!) }.buttonStyle(QuietButton())
        Spacer(minLength: 0)
        Button("ارجع") { login.walk(from: guide.screens.count - 1, guide, connected) }.buttonStyle(QuietButton())
      }
    }
    .task {
      while !Task.isCancelled, !isFloating || GuideWindow.shared.panel?.isVisible == true {
        try? await Task.sleep(for: .seconds(10))
        if !Task.isCancelled { await model.replies.refresh(in: store) }
      }
    }
  }

  private func listen() {
    isWorking = true
    Task {
      do {
        guard let service = try await model.replies.service(store) else { throw ServiceError.notOurs }
        failure = try await service.listen() ? nil : "رفض إنستجرام يبعت الإشعارات. راجع الشاشات من الأول، وجرّب تاني."
        await model.replies.refresh(in: store)
        if failure == nil { login.repliesAsked = connected; finish() }
      } catch { (failure, isOldService) = (Failure.login(error, .instagram), error as? ServiceError == .missing) }
      isWorking = false
    }
  }

  private func finish() {
    login.shown[guide] = nil
    GuideWindow.shared.close()
    onDone()
  }
}

extension Guide {
  /// What the screens are for, so that many small ones are three things.
  func stages(of count: Int) -> [(title: String, from: Int, count: Int)] {
    switch self {
    case .instagram, .facebook: [("تطبيقك", 0, 5), ("بياناته", 5, count - 5), ("الموافقة", count, 0)]
    case .shared: [("صلاحياته", 0, 4), ("النشر", 4, count - 4), ("الموافقة", count, 0)]
    case .replies: [("الإشعارات", 0, 3), ("النشر", 3, count - 3)]
    case .pageReplies: [("الإشعارات", 0, 3), ("الرسايل", 3, count - 3), ("التجربة", count, 0)]
    }
  }
}

/// Meta's page drawn simply, with a ring around the place. `names` say it to who cannot see it.
struct GuidePicture: View {
  let id: String
  var names: [String] = []

  static let directory: URL? = {
    let bundled = Bundle.main.resourceURL?.appending(path: "Guide")
    #if DEBUG
      if let bundled, FileManager.default.fileExists(atPath: bundled.path) { return bundled }
      return URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Resources/Guide").standardized
    #else
      return bundled
    #endif
  }()
  static func image(_ id: String) -> NSImage? { directory.flatMap { NSImage(contentsOf: $0.appending(path: "\(id).pdf")) } }

  var body: some View {
    if let image = Self.image(id) {
      Image(nsImage: image).resizable().scaledToFit()
        .clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
        .frame(maxWidth: 560, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(names.joined(separator: "، ")).accessibilityHidden(names.isEmpty)
    }
  }
}

/// The same screen over the browser, so nobody goes back and forth. It never takes the keyboard by itself.
@MainActor final class GuideWindow {
  static let shared = GuideWindow()
  private(set) var panel: NSPanel?

  func show(_ guide: ConnectGuide) {
    let panel = panel ?? make()
    self.panel = panel
    panel.contentView = Host(rootView: Floating(guide: guide))
    panel.orderFrontRegardless()
  }

  func close() {
    panel?.close()
    panel = nil
  }

  private func make() -> NSPanel {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 620), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: true)
    panel.title = "اربط حساباتك"
    panel.level = .floating
    panel.hidesOnDeactivate = false  // the browser is in front all the time
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentMinSize = NSSize(width: 360, height: 420)
    if let screen = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: screen.maxX - 440, y: screen.maxY - 680)) }
    return panel
  }

  /// The browser is the one in front, and the first click must not be lost.
  private final class Host: NSHostingView<Floating> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  }

  private struct Floating: View {
    let guide: ConnectGuide
    @AppStorage("theme") private var theme = AppTheme.paper

    var body: some View {
      ScrollView { guide.padding(20).frame(maxWidth: .infinity, alignment: .leading) }
        .foregroundStyle(.token(.fg)).background(.token(.card))
        .environment(\.layoutDirection, .rightToLeft).environment(\.appTheme, theme).environment(\.locale, .western)
    }
  }
}
