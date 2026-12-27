import AppKit
import ReelStudioCore
import SwiftUI

/// Connects the user's channel through a Google project of their own. Optional, and apart from the service.
struct YouTubeForm: View {
  let model: AppModel
  let store: ReelStore
  @State var isOpen = false
  @State private var clientID = ""
  @State private var secret = ""
  @State private var failure: String?
  @State private var isWaiting = false
  @State private var isDropping = false
  @State private var signIn: Task<Void, Never>?

  var body: some View {
    let channel = model.publisher.channel
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 0) {
          Text("يوتيوب").font(.plex(15))
          Note(channel.map { "مربوط بقناة \($0)." } ?? "مش مربوط. اختياري.")
        }
        .accessibilityElement(children: .combine)
        Spacer()
        if channel != nil { Button("افصله") { isDropping = true }.buttonStyle(QuietButton()) }
        if !isOpen { Button(channel == nil ? "اربطه" : "اربطه تاني") { isOpen = true }.buttonStyle(QuietButton()) }
      }
      .frame(minHeight: 56)
      if isOpen { form }
    }
    .confirmationDialog("تفصل يوتيوب؟", isPresented: $isDropping) {
      Button("افصل", role: .destructive) {
        do { try model.publisher.disconnectYouTube() } catch { failure = Failure.youTube(error) }
      }
    } message: {
      Text("اللي اترفع خلاص هينزل في ميعاده من يوتيوب نفسه، ومش هينفع تلغيه من هنا بعد الفصل. اللي لسه ما اترفعش مش هينزل.")
    }
  }

  @ViewBuilder private var form: some View {
    let isAgain = model.publisher.channel != nil
    if isAgain {
      Note("لو نفس مشروع جوجل، سيب الخانتين فاضيين وادخل بحساب القناة على طول.")
    } else {
      Steps([
        "افتح جوجل كلاود بحساب القناة، واعمل مشروع جديد بأي اسم.",
        "شغّل خدمة YouTube Data API للمشروع: دوس Enable.",
        "جهّز شاشة الموافقة: اختار External، واكتب الإيميل بتاعك، وبعدها دوس Publish app. لو سبتها Testing، الربط هيقف كل 7 أيام.",
        "اعمل المفتاحين: دوس Create client، واختار Desktop app، وانسخ الاتنين هنا.",
        "دوس «ادخل بحساب جوجل» تحت. هتظهر صفحة بتقول إن التطبيق مش موثّق (Google hasn’t verified this app). ده طبيعي، لأنه تطبيقك انت. دوس Advanced، وبعدها Go to، ووافق على كل الصلاحيات.",
      ])
      HStack(spacing: 12) {
        ForEach(Self.pages, id: \.title) { page in
          Button(page.title) { if let url = URL(string: page.url) { NSWorkspace.shared.open(url) } }
        }
      }
      .buttonStyle(QuietButton())
    }
    LabeledField(title: "Client ID", text: $clientID, isLatin: true)
    SecretField(title: "Client secret", text: $secret)
    if let failure { WarningRow(text: failure, isBad: true) }
    HStack(spacing: 12) {
      if isWaiting {
        ProgressView().controlSize(.small)
        Text("كمّل الدخول في المتصفح، وارجع هنا.").font(.plex(15))
        Button("إلغاء") { signIn?.cancel() }.buttonStyle(QuietButton())
      } else {
        Button("ادخل بحساب جوجل") { start() }.buttonStyle(QuietButton())
          .disabled(clientID.allSatisfy(\.isWhitespace) != secret.allSatisfy(\.isWhitespace) || (!isAgain && clientID.allSatisfy(\.isWhitespace)))
        Button("إلغاء") { isOpen = false }.buttonStyle(QuietButton())
      }
    }
  }

  private static let pages = [
    (title: "1. اعمل مشروع", url: "https://console.cloud.google.com/projectcreate"),
    (title: "2. شغّل الخدمة", url: "https://console.cloud.google.com/apis/library/youtube.googleapis.com"),
    (title: "3. شاشة الموافقة", url: "https://console.cloud.google.com/auth/overview"),
    (title: "4. المفتاحين", url: "https://console.cloud.google.com/auth/clients"),
  ]

  private func start() {
    (failure, isWaiting) = (nil, true)
    signIn = Task {
      do {
        try await model.publisher.connectYouTube(clientID: clientID, clientSecret: secret, in: store) { url in
          Task { @MainActor in NSWorkspace.shared.open(url) }
        }
        (clientID, secret, isOpen) = ("", "", false)
        model.handOver()
      } catch { if !Task.isCancelled { failure = Failure.youTube(error) } }
      isWaiting = false
    }
  }
}

extension Failure {
  static func youTube(_ error: any Error) -> String {
    switch error {
    case YouTubeError.offline: "مش قادرين نوصل لجوجل. اتأكد من النت وجرّب تاني."
    case YouTubeError.expired: "جوجل رفض البيانات. راجع الـ Client ID والـ secret، واتأكد إن النوع Desktop app."
    case YouTubeError.refused("no channel"): "الحساب ده مفيهوش قناة يوتيوب. اعمل قناة، أو ادخل بحساب القناة."
    case YouTubeError.refused("not finished"): "الدخول ما كملش في المتصفح. جرّب تاني، ووافق على كل الصلاحيات."
    case is YouTubeError: "جوجل رفض الخطوة دي. اتأكد إن YouTube Data API متفعّل في المشروع، وجرّب تاني."
    default: "مانفعش نحفظ الربط على الجهاز. جرّب تاني."
    }
  }
}
