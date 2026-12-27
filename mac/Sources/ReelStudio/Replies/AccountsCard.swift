import AppKit
import ReelStudioCore
import SwiftUI

/// The customer's own accounts: where the service runs, and which Instagram it answers for.
struct AccountsCard: View {
  let model: AppModel
  let store: ReelStore
  @State private var cloudflareKey = ""
  @State private var keys = InstagramKeys()
  @State private var isWorking = false
  @State private var isAddingPage = false
  @State private var isDroppingPage = false
  @State private var pageKey = ""
  @State private var pageID = ""
  @State private var isInstalling = false
  @State private var isConnecting = false
  @State private var isDisconnecting = false
  @State private var failure: String?

  private var replies: Replies { model.replies }
  private var needsConnecting: Bool {
    [.notConnected, .stopped(.expired), .stopped(.wrongSecret), .stopped(.permission)].contains(replies.state)
  }

  var body: some View {
    Card("الحسابات", .folder) {
      RepliesStatus(model: model)
      if let failure { WarningRow(text: failure, isBad: true) }
      Group {
        if [.notInstalled, .stopped(.keys), .stopped(.notOurs)].contains(replies.state) || isInstalling { install } else { installed }
        if replies.forMeta != nil {
          Rectangle().fill(.token(.border)).frame(height: 1)
          if needsConnecting || isConnecting { connect } else { connected }
          Rectangle().fill(.token(.border)).frame(height: 1)
          facebook
        }
      }
      .disabled(isWorking)
      if isWorking {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("بنجهّز. ممكن ياخد دقيقة.").font(.plex(13)).foregroundStyle(.token(.muted))
        }
      }
    }
    .confirmationDialog("تفصل إنستجرام؟", isPresented: $isDisconnecting) {
      Button("افصل", role: .destructive) { attempt { try await replies.disconnect(in: store) } }
    } message: {
      Text("الردود هتقف، والريلز المجدولة على إنستجرام مش هتنزل، لحد ما تربطه تاني. الكلمات والسجل مش هيتمسحوا.")
    }
    .confirmationDialog("تفصل صفحة فيسبوك؟", isPresented: $isDroppingPage) {
      Button("افصل", role: .destructive) { attempt { try await model.publisher.disconnectFacebook(in: store) } }
    } message: {
      Text("الريلز المجدولة على فيسبوك مش هتنزل لحد ما تربطها تاني.")
    }
  }

  // MARK: Service

  @ViewBuilder private var install: some View {
    SecretField(title: "مفتاح Cloudflare", text: $cloudflareKey)
    note("بنستخدمه مرة واحدة ومش بنحفظه. محتاج تعديل لـ Workers Scripts وWorkers KV Storage وD1.")
    HStack(spacing: 12) {
      Button("شغّل الخدمة") {
        attempt {
          try await replies.install(key: cloudflareKey, in: store)
          (cloudflareKey, isInstalling) = ("", false)
        }
      }
      .buttonStyle(PrimaryButton()).disabled(cloudflareKey.allSatisfy(\.isWhitespace))
      link("اعمل المفتاح", "https://dash.cloudflare.com/profile/api-tokens")
      if isInstalling { Button("إلغاء") { (cloudflareKey, isInstalling) = ("", false) }.buttonStyle(QuietButton()) }
    }
  }

  private var installed: some View {
    row("خدمة الردود", "على حسابك في Cloudflare") {
      Button("شغّلها تاني") { isInstalling = true }.buttonStyle(QuietButton())
    }
  }

  // MARK: Instagram

  @ViewBuilder private var connect: some View {
    if let forMeta = replies.forMeta {
      copyRow("عنوان الإشعارات", forMeta.webhook)
      copyRow("كلمة التأكيد", forMeta.word, isSecret: true)
      copyRow("عنوان سياسة الخصوصية", forMeta.privacy)
    }
    SecretField(title: "مفتاح إنستجرام", text: $keys.token)
    SecretField(title: "المفتاح السري للتطبيق", text: $keys.appSecret)
    if keys.isFacebook {
      LabeledField(title: "رقم التطبيق", text: $keys.appID, isLatin: true)
      LabeledField(title: "رقم حساب إنستجرام", text: $keys.userID, isLatin: true)
    }
    note("المفاتيح بتتقفل بتشفير على حسابك انت. مش بتوصل لحد تاني.")
    HStack(spacing: 12) {
      Button("اربط إنستجرام") {
        attempt {
          try await replies.connect(keys, in: store)
          (keys, isConnecting) = (InstagramKeys(), false)
        }
      }
      .buttonStyle(PrimaryButton()).disabled(!keys.isComplete)
      link("افتح صفحة Meta", "https://developers.facebook.com/apps/")
      if isConnecting { Button("إلغاء") { (keys, isConnecting) = (InstagramKeys(), false) }.buttonStyle(QuietButton()) }
    }
  }

  private var connected: some View {
    row("إنستجرام", "الحساب اللي بنرد عليه") {
      Button("اربطه تاني") { isConnecting = true }.buttonStyle(QuietButton())
      Button("افصله") { isDisconnecting = true }.buttonStyle(QuietButton())
    }
  }

  // MARK: Facebook

  private static func detail(_ page: Publisher.Page?) -> String {
    switch page {
    case nil: "بنشوف حالتها."
    case Publisher.Page.none?: "مش مربوطة. إنستجرام مش محتاجها."
    case .on?: "مربوطة، والريلز بتنزل عليها."
    case .expired?: "الربط انتهى، فالريلز مش هتنزل عليها. اربطها تاني."
    }
  }

  @ViewBuilder private var facebook: some View {
    let page = model.publisher.facebook
    let isOn = page == .on
    row("صفحة فيسبوك", Self.detail(page)) {
      if isOn || page == .expired { Button("افصلها") { isDroppingPage = true }.buttonStyle(QuietButton()) }
      if !isOn && page != nil && !isAddingPage {
        Button("اربطها") { isAddingPage = true }.buttonStyle(QuietButton())
      }
    }
    if isAddingPage && !isOn {
      SecretField(title: "مفتاح فيسبوك", text: $pageKey)
      LabeledField(title: "رقم الصفحة", text: $pageID, isLatin: true)
      HStack(spacing: 12) {
        Button("اربط الصفحة") {
          attempt {
            try await model.publisher.connectFacebook(token: pageKey, page: pageID, in: store)
            (pageKey, pageID, isAddingPage) = ("", "", false)
          }
        }
        .buttonStyle(QuietButton()).disabled(pageKey.isEmpty || pageID.isEmpty)
        Button("إلغاء") { (pageKey, pageID, isAddingPage) = ("", "", false) }.buttonStyle(QuietButton())
      }
    }
  }

  // MARK: Pieces

  private func row(_ title: String, _ detail: String, @ViewBuilder actions: () -> some View) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.plex(15))
        Text(detail).font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .accessibilityElement(children: .combine)
      Spacer()
      actions()
    }
    .frame(minHeight: 56)
  }

  private func copyRow(_ title: String, _ value: String, isSecret: Bool = false) -> some View {
    row(title, isSecret ? String(repeating: "•", count: 12) : value) {
      Button("انسخ") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
      }
      .buttonStyle(QuietButton()).accessibilityLabel("انسخ \(title)")
    }
  }

  private func note(_ text: String) -> some View { Text(text).font(.plex(13)).foregroundStyle(.token(.muted)) }

  private func link(_ title: String, _ address: String) -> some View {
    Button(title) { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }.buttonStyle(QuietButton())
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
