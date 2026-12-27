import AppKit
import ReelStudioCore
import SwiftUI

/// Connects the user's channel through a Google project of their own. Optional, and apart from the service.
struct YouTubeForm: View {
  let model: AppModel
  @State private var isOpen = false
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
      Text("اللي اترفع خلاص هينزل في ميعاده من يوتيوب نفسه. اللي لسه ما اترفعش مش هينزل.")
    }
  }

  @ViewBuilder private var form: some View {
    Note("من Google Cloud: اعمل مشروع، وفعّل YouTube Data API v3، وانشر شاشة الموافقة (In production)، واعمل OAuth client نوعه Desktop app. لو سبتها Testing، الربط هيقف بعد 7 أيام.")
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
          .disabled(clientID.allSatisfy(\.isWhitespace) || secret.allSatisfy(\.isWhitespace))
        Button("افتح Google Cloud") {
          if let url = URL(string: "https://console.cloud.google.com/apis/library/youtube.googleapis.com") { NSWorkspace.shared.open(url) }
        }
        .buttonStyle(QuietButton())
        Button("إلغاء") { isOpen = false }.buttonStyle(QuietButton())
      }
    }
  }

  private func start() {
    (failure, isWaiting) = (nil, true)
    signIn = Task {
      do {
        try await model.publisher.connectYouTube(clientID: clientID, clientSecret: secret) { url in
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
