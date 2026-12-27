import AppKit
import ReelStudioCore
import SwiftUI

/// The customer's own accounts: where the service runs, and which Instagram it answers for.
struct AccountsCard: View {
  let model: AppModel
  let store: ReelStore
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
      if let failure { WarningRow(text: failure, isBad: true) }
      Group {
        if [.notInstalled, .stopped(.keys), .stopped(.notOurs)].contains(replies.state) || isInstalling { install } else { installed }
        if replies.forMeta != nil {
          Rectangle().fill(.token(.border)).frame(height: 1)
          if needsConnecting || isConnecting { connect } else { connected }
          Rectangle().fill(.token(.border)).frame(height: 1)
          facebook
        }
        Rectangle().fill(.token(.border)).frame(height: 1)
        YouTubeForm(model: model, store: store)
      }
      .disabled(isWorking)
      if isWorking {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("بنجهّز. ممكن ياخد دقيقة.").font(.plex(13)).foregroundStyle(.token(.muted))
        }
      }
    }
    .onChange(of: model.wantedForm, initial: true) {
      switch model.wantedForm {
      case .install?: isInstalling = true
      case .connect?: isConnecting = true
      case .facebook?: isAddingPage = true
      case nil: return
      }
      model.wantedForm = nil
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

  private var install: some View {
    ServiceForm(model: model, store: store, onCancel: isInstalling ? { isInstalling = false } : nil) { isInstalling = false }
  }

  private var installed: some View {
    row("خدمة الردود والنشر", "على حسابك في Cloudflare") {
      Button("شغّلها تاني") { isInstalling = true }.buttonStyle(QuietButton())
    }
  }

  // MARK: Instagram

  private var connect: some View {
    InstagramForm(model: model, store: store, onCancel: isConnecting ? { isConnecting = false } : nil) { isConnecting = false }
  }

  private var connected: some View {
    row("إنستجرام", "الحساب اللي بننشر عليه وبنرد") {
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
