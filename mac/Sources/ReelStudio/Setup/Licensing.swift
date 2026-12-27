import AppKit
import Foundation
import Observation
import ReelStudioCore
import SwiftUI

/// Whether this copy was paid for. A build without our public key, as during development, asks for nothing.
@MainActor @Observable
final class Licensing {
  enum State: Equatable {
    case notNeeded, missing, bad, unreadable
    /// The build itself is wrong: our own mistake, and it must not open for everyone.
    case brokenBuild
    case tooNew(updatesUntil: Date)
    case good(updatesUntil: Date)

    var isOpen: Bool {
      switch self {
      case .notNeeded, .good: true
      default: false
      }
    }
  }

  private(set) var state: State
  @ObservationIgnored private let publicKey: Data?
  @ObservationIgnored private let built: Date
  @ObservationIgnored private let secrets: SecretStore

  init(
    publicKey: String? = Licensing.bundled("ReelStudioLicenceKey"),
    built: Date = Licensing.bundled("ReelStudioBuilt").flatMap(Licensing.day) ?? .distantFuture,
    secrets: SecretStore = SecretStore()
  ) {
    let key = publicKey.flatMap { Data(base64Encoded: $0) }.flatMap { $0.count == 32 ? $0 : nil }
    (self.publicKey, self.built, self.secrets) = (key, built, secrets)
    state = publicKey == nil ? .notNeeded : key == nil ? .brokenBuild : .missing
    read()
  }

  private nonisolated static func bundled(_ name: String) -> String? {
    Bundle.main.object(forInfoDictionaryKey: name) as? String
  }
  nonisolated static func day(_ text: String) -> Date? {
    try? Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().parse(text)
  }

  /// A Keychain that does not answer is not the same as no key: the customer is not asked to buy again.
  func read() {
    guard publicKey != nil else { return }
    do { state = try secrets.get(.license).map(check) ?? .missing } catch { state = .unreadable }
  }

  private func check(_ text: String) -> State {
    guard let publicKey else { return .notNeeded }
    do throws(PurchaseError) {
      return .good(updatesUntil: try Purchase(text, publicKey: publicKey, built: built).updatesUntil)
    } catch {
      switch error {
      case .bad: return .bad
      case .tooNew(let until): return .tooNew(updatesUntil: until)
      }
    }
  }

  /// Until when new versions are paid for. nil: no key is needed, or there is none.
  var paidUntil: Date? {
    switch state {
    case .good(let until), .tooNew(let until): until
    default: nil
    }
  }

  /// A key that does not work never takes the place of one that does.
  func enter(_ text: String) throws {
    let new = check(text)
    guard new.isOpen else {
      if !state.isOpen { state = new }
      return
    }
    try secrets.set(text, for: .license)
    state = new
  }
}

extension Licensing.State {
  var text: String {
    switch self {
    case .notNeeded: "نسخة تطوير، من غير ترخيص."
    case .brokenBuild: "النسخة دي فيها عيب من عندنا، مش منك. حمّل النسخة تاني من رابط الشراء."
    case .missing: "الصق مفتاح الشراء اللي وصلك في الإيميل."
    case .bad: "المفتاح ده مش مظبوط. انسخه من الإيميل كامل، من أول RS1 لآخره."
    case .unreadable: "مش قادرين نقرا المفتاح من سلسلة مفاتيح الماك. افتح قفلها وحاول تاني، أو الصق مفتاحك من الإيميل من جديد. مش محتاج تشتري تاني."
    case .tooNew(let until):
      "المفتاح سليم، بس النسخة دي نزلت بعد فترة تحديثاتك (لحد \(ArabicDate.full(until))). ثبّت آخر نسخة قبل التاريخ ده وهتفضل شغالة على طول، أو جدّد."
    case .good(let until): "متفعّل. التحديثات لحد \(ArabicDate.full(until))، والنسخة اللي عندك شغالة على طول."
    }
  }
}

/// Instead of the pages, until there is a key. The service at the customer's account goes on without it.
struct LicenceView: View {
  let model: AppModel
  private var licensing: Licensing { model.licensing }
  @State private var key = ""
  @State private var failure: String?

  var body: some View {
    VStack(spacing: 16) {
      IconView(.lock, size: 44).foregroundStyle(.token(.muted))
      Text("فعّل Reel Studio").font(.plex(28, .semibold)).accessibilityAddTraits(.isHeader)
      Text(licensing.state.text).font(.plex(15)).foregroundStyle(.token(.muted)).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      if licensing.state != .brokenBuild {
        SecretField(title: "مفتاح الشراء", text: $key)
        HStack(spacing: 12) {
          Button("فعّل") { enter() }.buttonStyle(PrimaryButton()).disabled(key.allSatisfy(\.isWhitespace))
          if licensing.state == .unreadable {
            Button("اقرا المحفوظ تاني") {
              licensing.read()
              Task { await model.load() }
            }
            .buttonStyle(QuietButton())
          }
        }
      }
      if let older = model.feed?.older, licensing.paidUntil != nil {
        Button("حمّل النسخ الأقدم") { NSWorkspace.shared.open(older) }.buttonStyle(QuietButton())
      }
      if let failure { WarningRow(text: failure, isBad: true) }
      Text("ريلزك المتسلّمة وردودك شغالين على خدمتك زي ما هم.").font(.plex(13)).foregroundStyle(.token(.muted))
    }
    .foregroundStyle(.token(.fg))
    .frame(maxWidth: 460).padding(32).card()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func enter() {
    failure = nil
    do { try licensing.enter(key) } catch { failure = "مش قادرين نحفظ المفتاح على الماك. حاول تاني." }
    guard licensing.state.isOpen else { return }
    key = ""
    Task { await model.load() }
  }
}

/// "There is a new one", and the way to it. The app does not replace itself.
struct UpdateRow: View {
  let model: AppModel

  var body: some View {
    if let update = model.update {
      HStack(spacing: 12) {
        IconView(.info)
        Text("نزلت نسخة \(update.version).").font(.plex(15))
        Spacer()
        Button("حمّلها") { NSWorkspace.shared.open(update.download) }.buttonStyle(QuietButton())
      }
      .foregroundStyle(.token(.fg)).padding(.horizontal, 20).frame(minHeight: 60).card()
    }
  }
}
