import AppKit
import ReelStudioCore
import SwiftUI

/// Connects the user's channel through a Google project of their own. Optional, and apart from the service.
struct YouTubeForm: View {
  let model: AppModel
  let store: ReelStore
  var onDone: () -> Void = {}
  var body: some View { VStack(alignment: .leading, spacing: 12) { form } }

  @ViewBuilder private var form: some View {
    @Bindable var signIn = model.youTubeSignIn
    let isAgain = model.publisher.channel != nil
    if isAgain {
      Note("لو نفس مشروع جوجل، سيب الخانتين فاضيين وادخل بحساب القناة على طول. عشان تاريخ المشاهدات يظهر، شغّل خدمة الأرقام الأول، ووافق على كل الصلاحيات.")
      Button(Self.pages[2].title) { if let url = URL(string: Self.pages[2].url) { NSWorkspace.shared.open(url) } }.buttonStyle(QuietButton())
    } else {
      Steps(Self.steps)
      HStack(spacing: 12) {
        ForEach(Self.pages, id: \.title) { page in
          Button(page.title) { if let url = URL(string: page.url) { NSWorkspace.shared.open(url) } }
        }
      }
      .buttonStyle(QuietButton())
    }
    LabeledField(title: "Client ID", text: $signIn.clientID, isLatin: true)
    SecretField(title: "Client secret", text: $signIn.secret)
    if let failure = signIn.failure { WarningRow(text: failure, isBad: true) }
    HStack(spacing: 12) {
      if signIn.isWaiting {
        ProgressView().controlSize(.small)
        Text("كمّل الدخول في المتصفح، وارجع هنا.").font(.plex(15))
        Button("إلغاء") { signIn.cancel() }.buttonStyle(QuietButton())
      } else {
        Button("ادخل بحساب جوجل") { signIn.start(model, store, onDone: onDone) }.buttonStyle(PrimaryButton())
          .disabled(!signIn.isReady(isAgain: isAgain))
        Button("إلغاء", action: onDone).buttonStyle(QuietButton())
      }
    }
  }

  /// The kind Google has for an app only its maker uses: nothing to verify, and no end after 7 days. An ordinary one
  /// cannot be published without a website and a privacy page. No line starts with a Latin word: it would be laid out backwards.
  static let steps = [
    "افتح أول صفحة بحساب جوجل اللي عليه قناتك. لو عندك كذا حساب، اتأكد من الصورة اللي فوق. أي حساب تاني مش هينفع يدخل بعد كده.",
    "اختار Desktop app، ووافق على سياسة جوجل، ودوس Continue.",
    "هيظهر Client ID وClient secret. انسخ الاتنين هنا قبل ما تقفل النافذة، لأن التاني مابيظهرش غير مرة واحدة.",
    "افتح تاني صفحة، واتأكد إن اسم المشروع اللي فوق personal-mode-app، ودوس Enable.",
    "افتح تالت صفحة، ودوس Enable كمان. دي اللي بتجيب تاريخ المشاهدات والمشتركين.",
    "دوس «ادخل بحساب جوجل» تحت، واختار نفس الحساب، ووافق على كل الصلاحيات.",
  ]
  static let pages = [
    (title: "1. اعمل المفتاحين", url: "https://console.cloud.google.com/auth/overview/personal"),
    (title: "2. شغّل خدمة يوتيوب", url: "https://console.cloud.google.com/apis/library/youtube.googleapis.com"),
    (title: "3. شغّل خدمة الأرقام", url: "https://console.cloud.google.com/apis/library/youtubeanalytics.googleapis.com"),
  ]
}

/// What was typed, and the wait for the browser. Not in the form: closing it must not lose either.
@MainActor @Observable
final class YouTubeSignIn {
  var clientID = ""
  var secret = ""
  private(set) var failure: String?
  private(set) var isWaiting = false
  @ObservationIgnored private var task: Task<Void, Never>?

  func isReady(isAgain: Bool) -> Bool {
    let (hasID, hasSecret) = (!clientID.allSatisfy(\.isWhitespace), !secret.allSatisfy(\.isWhitespace))
    return hasID == hasSecret && (isAgain || hasID)
  }

  func cancel() { task?.cancel() }

  func start(_ model: AppModel, _ store: ReelStore, onDone: @escaping () -> Void) {
    guard !isWaiting else { return }
    (failure, isWaiting) = (nil, true)
    task = Task {
      do {
        try await model.publisher.connectYouTube(clientID: clientID, clientSecret: secret, in: store) { url in
          Task { @MainActor in NSWorkspace.shared.open(url) }
        }
        (clientID, secret) = ("", "")
        onDone()
        model.handOver()
        await model.pullNumbers()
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
    case is YouTubeError: "جوجل رفض الخطوة دي. اتأكد إنك دوست Enable في صفحة خدمة يوتيوب. لو لسه دايسها، استنى دقيقتين وجرّب تاني."
    default: "مانفعش نحفظ الربط على الجهاز. جرّب تاني."
    }
  }
}
