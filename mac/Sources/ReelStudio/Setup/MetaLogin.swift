import AppKit
import ReelStudioCore
import SwiftUI

/// The visit to Meta's page, from the button until the account is connected. Kept while the user looks at other pages.
@MainActor @Observable
final class MetaLogin {
  /// The app's number and its configuration's, by the platform. Not secret, so they are kept.
  var numbers: [String: String] { didSet { defaults.set(numbers, forKey: "guide.numbers") } }
  /// Typed again after the app was closed: it is never written on this Mac.
  var secrets: [Platform: String] = [:]
  /// The page is on another app than Instagram's. nil: not said, so as it was connected before.
  var hasOwnApp: Bool? { didSet { defaults.set(hasOwnApp, forKey: "guide.own") } }
  /// How many screens are done, by the guide and the service: another address has to be pasted again.
  var done: [String: Int] { didSet { defaults.set(done, forKey: "guide.done") } }
  /// The service whose signals were asked for after the replies' screens.
  var repliesAsked: String? { didSet { defaults.set(repliesAsked, forKey: "guide.replies") } }
  /// The screen whose page was opened, here or over the browser: what comes after it is the main button then.
  var opened: String?
  /// A screen gone back to. `walks`: the ones after it are gone through again too, and not only this one.
  var shown: [Guide: (index: Int, walks: Bool)] = [:]
  /// The apps that surely have a privacy page.
  var withPrivacy: [String] { didSet { defaults.set(withPrivacy, forKey: "guide.privacy") } }
  private(set) var waiting: Platform?
  private(set) var choices: [FacebookPage] = []
  private(set) var failure: (place: Platform, text: String)?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored let defaults: UserDefaults
  @ObservationIgnored let open: @MainActor (URL) -> Void
  @ObservationIgnored private let pause: @Sendable () async throws -> Void

  init(
    open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
    pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) },
    defaults: UserDefaults = .standard
  ) {
    (self.open, self.pause, self.defaults) = (open, pause, defaults)
    numbers = defaults.dictionary(forKey: "guide.numbers") as? [String: String] ?? [:]
    done = defaults.dictionary(forKey: "guide.done") as? [String: Int] ?? [:]
    repliesAsked = defaults.string(forKey: "guide.replies")
    withPrivacy = defaults.stringArray(forKey: "guide.privacy") ?? []
    hasOwnApp = defaults.object(forKey: "guide.own") as? Bool
  }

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
      await run(place, isTried: app?.appSecret != nil, model, store, onDone) { service in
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
      await run(place, isTried: true, model, store, onDone) { service in
        try await service.chooseLogin(page.id)
        return true
      }
    }
  }

  /// `work` returns whether it is over. `isTried`: the secret was just taken by Meta, so a refusal is about something else.
  private func run(
    _ place: Platform, isTried: Bool, _ model: AppModel, _ store: ReelStore, _ onDone: () -> Void, _ work: (ReplyService) async throws -> Bool
  ) async {
    do {
      guard let service = try await model.replies.service(store) else { throw ServiceError.notOurs }
      guard try await work(service) else { return }  // the user chooses
      secrets[place] = nil
      if place == .facebook { hasOwnApp = nil }  // the service says it from now on
      await model.replies.refresh(in: store)
      await model.publisher.look(in: store)
      await model.noteSetup()
      onDone()
    } catch {
      if Task.isCancelled { return }
      failure = (place, Failure.login(error, place))
      // The screen itself is shown, not only named.
      if [ServiceError.refused("refused"), .refused("expired")].contains(error as? ServiceError) {
        for guide in Guide.allCases where guide.place == place && ![.replies, .pageReplies].contains(guide) {
          if !isTried && guide != .shared { goBack(to: .secret, guide) } else { shown[guide] = (guide.screens.firstIndex { $0.page == .configuration || $0.page == .page } ?? 0, true) }
        }
      }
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
    case ServiceError.refused("secret"): "المفتاح ده مش بتاع التطبيق ده. دوس Show تاني، وانسخه كامل."
    case ServiceError.refused("expired"), ServiceError.refused("refused"): "رفضت Meta الربط. راجع الشاشات من اللي قدامك دي، وجرّب تاني."
    case ServiceError.refused("short"): "المفتاح اللي وصلنا مؤقت. من Configurations اختار Never لمدة المفتاح، واربط تاني."
    case ServiceError.refused("unreachable"): "\(place.title) مش بيرد دلوقتي. جرّب تاني بعد دقيقة."
    case ServiceError.refused: "الربط ما كملش. دوس «اربط» تاني."
    case ServiceError.missing: "خدمتك أقدم من الربط بزرار. حدّثها الأول."
    default: setup(error)
    }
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
