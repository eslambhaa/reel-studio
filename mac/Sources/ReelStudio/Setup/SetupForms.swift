import AppKit
import ReelStudioCore
import SwiftUI

enum SetupLinks {
  /// Opens Cloudflare's page with the three permissions already chosen:
  /// developers.cloudflare.com/fundamentals/api/how-to/account-owned-token-template
  static let cloudflareKey: URL = {
    let permissions = ["workers_scripts", "workers_kv_storage", "d1"].map { #"{"key":"\#($0)","type":"edit"}"# }
    var url = URLComponents(string: "https://dash.cloudflare.com/profile/api-tokens")!
    url.queryItems = [
      URLQueryItem(name: "permissionGroupKeys", value: "[\(permissions.joined(separator: ","))]"),
      URLQueryItem(name: "accountId", value: "*"), URLQueryItem(name: "zoneId", value: "all"),
      URLQueryItem(name: "name", value: "Reel Studio"),
    ]
    return url.url!
  }()
  static let cloudflareAccount = URL(string: "https://dash.cloudflare.com/sign-up")!
  static let meta = URL(string: "https://developers.facebook.com/apps/")!
  static let explorer = URL(string: "https://developers.facebook.com/tools/explorer/")!
}

/// Puts the service on the user's Cloudflare account.
struct ServiceForm: View {
  let model: AppModel
  let store: ReelStore
  var onCancel: (() -> Void)?
  var onDone: () -> Void = {}
  @State private var failure: String?
  @State private var isWorking = false
  @State private var keeps = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.replies.keepsCloudflareKey { kept } else { typed }
      if isWorking { Working() }
    }
    .disabled(isWorking)
  }

  @ViewBuilder private var kept: some View {
    Note("مفتاح Cloudflare محفوظ على جهازك، فمش محتاج تكتبه.")
    if let failure { WarningRow(text: failure, isBad: true) }
    HStack(spacing: 12) {
      Button(model.replies.hasNewerService ? "حدّث الخدمة" : "شغّل الخدمة تاني") { work { try await model.replies.update(in: store) } }.buttonStyle(PrimaryButton())
      Button("امسح المفتاح") {
        do { try model.replies.forgetCloudflareKey() } catch { failure = Failure.setup(error) }
      }
      .buttonStyle(QuietButton())
      if let onCancel { Button("إلغاء", action: onCancel).buttonStyle(QuietButton()) }
    }
  }

  @ViewBuilder private var typed: some View {
    SecretField(title: "مفتاح Cloudflare", text: Bindable(model.replies).typedCloudflareKey)
    Note("الصفحة بتفتح والصلاحيات التلاتة مختارة. كمّل للملخص، واعمل المفتاح، وانسخه هنا.")
    SwitchRow(
      title: "احفظ المفتاح على جهازي", detail: "في Keychain بتاع الماك بس، عشان التحديث الجاي يبقى بدوسة. من غيره بنستخدمه مرة وننساه.", isOn: $keeps)
    if let failure { WarningRow(text: failure, isBad: true) }
    HStack(spacing: 12) {
      Button("شغّل الخدمة") {
        work {
          try await model.replies.install(key: model.replies.typedCloudflareKey, keeping: keeps, in: store)
          model.replies.typedCloudflareKey = ""
        }
      }.buttonStyle(PrimaryButton()).disabled(model.replies.typedCloudflareKey.allSatisfy(\.isWhitespace))
      Button("اعمل المفتاح") { NSWorkspace.shared.open(SetupLinks.cloudflareKey) }.buttonStyle(QuietButton())
      if let onCancel { Button("إلغاء", action: onCancel).buttonStyle(QuietButton()) }
    }
  }

  private func work(_ job: @escaping @MainActor () async throws -> Void) {
    Task {
      (failure, isWorking) = (nil, true)
      do {
        try await job()
        await model.noteSetup()
        onDone()
      } catch { failure = Failure.setup(error) }
      isWorking = false
    }
  }
}

/// Connects the user's Instagram through an app of their own at Meta.
struct InstagramForm: View {
  let model: AppModel
  let store: ReelStore
  var onCancel: (() -> Void)?
  var onDone: () -> Void = {}
  @State private var failure: String?
  @State private var isWorking = false

  private var keys: InstagramKeys { model.replies.typedKeys }

  var body: some View {
    let typed = Bindable(model.replies).typedKeys
    VStack(alignment: .leading, spacing: 12) {
      if let forMeta = model.replies.forMeta {
        Note("التلات حاجات دول هتلصقهم في صفحة تطبيقك عند Meta:")
        CopyRow(title: "عنوان الإشعارات", value: forMeta.webhook)
        CopyRow(title: "كلمة التأكيد", value: forMeta.word, isSecret: true)
        CopyRow(title: "عنوان سياسة الخصوصية", value: forMeta.privacy)
        Note("وهات منها دول:")
      }
      SecretField(title: "مفتاح إنستجرام", text: typed.token)
      SecretField(title: "المفتاح السري للتطبيق", text: typed.appSecret)
      if keys.isFacebook {
        LabeledField(title: "رقم التطبيق", text: typed.appID, isLatin: true)
        LabeledField(title: "رقم حساب إنستجرام", text: typed.userID, isLatin: true)
      }
      Note("المفاتيح بتتقفل بتشفير على حسابك انت. مش بتوصل لحد تاني.")
      if let missing = Self.missing(keys) { Note(missing) }
      if let failure { WarningRow(text: failure, isBad: true) }
      HStack(spacing: 12) {
        Button("اربط إنستجرام") { connect() }.buttonStyle(PrimaryButton()).disabled(!keys.isComplete)
        Button("افتح صفحة Meta") { NSWorkspace.shared.open(SetupLinks.meta) }.buttonStyle(QuietButton())
        if let onCancel { Button("إلغاء", action: onCancel).buttonStyle(QuietButton()) }
      }
      if isWorking { Working() }
    }
    .disabled(isWorking)
  }

  /// Why the button is off, once something is typed. nil: nothing to say.
  static func missing(_ keys: InstagramKeys) -> String? {
    let numbers = keys.isFacebook ? [(keys.appID, "رقم التطبيق"), (keys.userID, "رقم حساب إنستجرام")] : []
    let fields = [(keys.token, "مفتاح إنستجرام"), (keys.appSecret, "المفتاح السري")] + numbers
    let empty = fields.filter { $0.0.allSatisfy(\.isWhitespace) }.map(\.1)
    return empty.isEmpty || empty.count == fields.count ? nil : "لسه مش مربوط. فاضل: \(empty.joined(separator: "، "))."
  }

  private func connect() {
    Task {
      (failure, isWorking) = (nil, true)
      do {
        try await model.replies.connect(keys, in: store)
        model.replies.typedKeys = InstagramKeys()
        await model.noteSetup()
        onDone()
      } catch { failure = Failure.setup(error) }
      isWorking = false
    }
  }
}

struct Note: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text).font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
  }
}

private struct Working: View {
  var body: some View {
    HStack(spacing: 8) {
      ProgressView().controlSize(.small)
      Text("بنجهّز. ممكن ياخد دقيقة.").font(.plex(13)).foregroundStyle(.token(.muted))
    }
    .accessibilityElement(children: .combine)
  }
}

struct CopyRow: View {
  let title: String
  let value: String
  var isSecret = false
  @State private var isCopied = false

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.plex(15))
        Text(verbatim: isSecret ? String(repeating: "•", count: 12) : value)
          .font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1).truncationMode(.middle)
      }
      .accessibilityElement(children: .combine)
      Spacer()
      Button(isCopied ? "اتنسخ" : "انسخ") {
        NSPasteboard.general.clearContents()
        // Asks clipboard managers not to keep it: nspasteboard.org
        if isSecret { NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        NSPasteboard.general.setString(value, forType: .string)
        isCopied = true
      }
      .buttonStyle(QuietButton()).accessibilityLabel("انسخ \(title)")
    }
    .frame(minHeight: 48)
  }
}
