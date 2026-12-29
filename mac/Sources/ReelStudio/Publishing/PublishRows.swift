import AppKit
import ReelStudioCore
import SwiftUI
import UniformTypeIdentifiers

/// An approved reel, platform by platform: where it is, and what the user can do about it.
struct PublishRows: View {
  let model: AppModel
  let entry: ReelEntry
  let library: Library
  @State private var failure: String?
  @State private var isBusy = false
  @State private var asking: Question?

  /// What cannot be taken back is asked about first.
  private enum Question {
    case retry(Post), stop(Post), notThere(Post), posted(Post)

    var post: Post {
      switch self {
      case .retry(let post), .stop(let post), .notThere(let post), .posted(let post): post
      }
    }
    var title: String {
      let name = post.platform.title
      return switch self {
      case .retry: "تنشره على \(name) دلوقتي؟"
      case .stop: "تشيل \(name) من الريل ده؟"
      case .notThere: "متأكد إنه مانزلش على \(name)؟"
      case .posted: "نزّلته على تيك توك خلاص؟"
      }
    }
    var button: String {
      switch self {
      case .retry: "انشره"
      case .stop: "شيله"
      case .notThere: "أيوه، مش موجود"
      case .posted: "أيوه، نزل"
      }
    }
    var message: String {
      switch self {
      case .retry: "هينزل للناس خلال كام دقيقة، ومش هينفع يترجع من هنا."
      case .stop: "مش هينزل عليها. باقي المنصات زي ما هي."
      case .notThere: "لو كان موجود ونشرته تاني، الناس هتشوفه مرتين."
      case .posted: "هيتعلّم منشور، ومش هنفكّرك بيه تاني."
      }
    }
  }

  /// Out on one platform, so the reel itself can no longer change, and each of the others is on its own.
  private var isPartlyOut: Bool { entry.posts.contains { [.published, .publishing, .unknown].contains($0.status) } }

  var body: some View {
    if let failure { WarningRow(text: failure, isBad: true) }
    progress(model.publisher.steps[entry.id], model.publisher.problems[entry.id])
    progress(model.publisher.youTubeSteps[entry.id], model.publisher.youTubeProblems[entry.id])
    ForEach(entry.posts.sorted { $0.platform.title < $1.platform.title }) { post in
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(post.platform.title).font(.plex(15))
          Spacer()
          post.badge
          if let url = post.delivery.url, url.scheme == "https" {
            Button("شوفه") { NSWorkspace.shared.open(url) }.buttonStyle(QuietButton())
              .accessibilityLabel("شوف الريل على \(post.platform.title)")
          }
        }
        .frame(minHeight: 44)
        if post.isBeingMadeReady(at: .now) {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("وصل لخدمتك، و\(post.platform.title) بيجهّز الفيديو. دقايق وينزل لوحده، حتى لو قفلت التطبيق.")
              .font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
          }
          .accessibilityElement(children: .combine)
        }
        if let text = post.failureText { WarningRow(text: text, isBad: true) }
        if let text = post.extraText { WarningRow(text: text) }
        if model.entries.asksWhoSees(post) {
          WarningRow(text: "افتح الريل من موبايل حد تاني واتأكد إنه ظاهر. لو مش ظاهر بعد ساعة، انشر تطبيقك عند Meta من Publish.")
        }
        actions(post)
      }
    }
    .disabled(isBusy)
    .confirmationDialog(
      asking?.title ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking
    ) { question in
      Button(question.button) { answer(question) }
      Button("إلغاء", role: .cancel) {}
    } message: { question in
      Text(question.message)
    }
  }

  @ViewBuilder private func progress(_ step: Publisher.Step?, _ problem: Publisher.Problem?) -> some View {
    if let step {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text(step.text).font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .accessibilityElement(children: .combine)
    } else if let problem {
      WarningRow(text: problem.text)
      if problem.isAboutAccounts {
        Button("افتح الحسابات") { Task { await model.show(.accounts) } }.buttonStyle(QuietButton())
      }
    }
  }

  private func answer(_ question: Question) {
    let post = question.post
    act {
      switch question {
      case .retry: try await library.store.retry(post.id, at: .now)
      case .stop: try await model.publisher.stop(post, in: library)
      case .notThere: try await model.publisher.settle(post, wasPublished: false, in: library)
      case .posted: try await library.store.postedByHand(post.id, at: .now)
      }
    }
  }

  @ViewBuilder private func actions(_ post: Post) -> some View {
    switch post.status {
    case .failed, .missed:
      HStack(spacing: 12) {
        if post.platform.isAutomatic { Button("انشره دلوقتي على \(post.platform.title)") { asking = .retry(post) } }
        if isPartlyOut { Button("مش عايزه على \(post.platform.title)") { asking = .stop(post) } }
      }
      .buttonStyle(QuietButton())
    case .unknown where !post.canBeSettled(at: model.now):
      Text("الرد من \(post.platform.title) ضاع في النص. بنتأكد لوحدنا نزل ولا لأ. استنى ربع ساعة.")
        .font(.plex(13)).foregroundStyle(.token(.muted))
    case .unknown:
      Text(post.question)
        .font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 12) {
        Button("نزل") { act { try await model.publisher.settle(post, wasPublished: true, in: library) } }
        Button("مانزلش") { asking = .notThere(post) }
      }
      .buttonStyle(QuietButton())
    case .scheduled where post.platform.isAutomatic && isPartlyOut:
      Button("ماتنزّلوش على \(post.platform.title)") { asking = .stop(post) }.buttonStyle(QuietButton())
    case .scheduled where post.platform == .tiktok: tiktok(post)
    default: EmptyView()
    }
  }

  @ViewBuilder private func tiktok(_ post: Post) -> some View {
    HStack(spacing: 12) {
      Button("احفظ الفيديو") { saveVideo() }
      Button("انسخ الكابشن") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.reel.caption(for: .tiktok), forType: .string)
      }
      Button("افتح تيك توك") {
        if let url = URL(string: "https://www.tiktok.com/tiktokstudio/upload") { NSWorkspace.shared.open(url) }
      }
    }
    .buttonStyle(QuietButton())
    Button("نزّلته على تيك توك") { asking = .posted(post) }
      .buttonStyle(QuietButton())
  }

  private func saveVideo() {
    guard let video = library.media.url(entry.reel.videoPath) else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "\(entry.reel.title.replacingOccurrences(of: "/", with: "-")).\(video.pathExtension)"
    guard panel.runModal() == .OK, let place = panel.url else { return }
    act {
      // The panel has already asked about replacing.
      try await Task.detached {
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: video, to: place)
      }.value
    }
  }

  private func act(_ work: @escaping () async throws -> Void) {
    Task {
      (failure, isBusy) = (nil, true)
      do { try await work() } catch { failure = Failure.publishing(error) }
      isBusy = false
      await model.load()
      model.handOver()
    }
  }
}

extension Failure {
  static func removing(_ error: any Error, from platform: Platform) -> String {
    let name = platform.title
    // The answer can be lost after the platform did it, and trying again is safe.
    let maybe = "\(name): مش متأكدين الريل اتمسح ولا لأ. "
    let still = "\(name): الريل ما اتمسحش. "
    return switch error {
    case ServiceError.offline, YouTubeError.offline, ServiceError.refused("unreachable"): maybe + "جرّب تاني لما الاتصال يرجع."
    case ServiceError.missing: still + "شغّل خدمتك أو حدّثها من صفحة الحسابات، وجرّب تاني."
    case ServiceError.refused("expired"), ServiceError.refused("not connected"), YouTubeError.expired: still + "الربط انتهى. اربطه تاني من صفحة الحسابات وجرّب."
    case ServiceError.refused("other account"), YouTubeError.otherChannel: still + "هو على حساب تاني غير المربوط دلوقتي. امسحه من هناك."
    case ServiceError.refused("not ours"): still + "خدمتك مش لاقياه عندها. امسحه من \(name)."
    case YouTubeError.usedUp: still + "حد يوتيوب اليومي خلص. جرّب بكرة."
    case ServiceError.refused, YouTubeError.refused: still + "المنصة رفضت. امسحه من \(platform == .youtube ? "YouTube Studio" : name)."
    case is ServiceError, is SecretError: still + "خدمتك ما ردتش صح. جرّب تاني."
    default: maybe + "جرّب تاني."
    }
  }

  static func publishing(_ error: any Error) -> String {
    switch error {
    case ServiceError.offline: "مفيش نت، والريل متسلّم للخدمة. مش هينفع يتغير غير لما نوصلها، عشان ما تنزلش النسخة القديمة."
    case YouTubeError.offline: "مفيش نت، والفيديو على يوتيوب. مش هينفع يتغير غير لما نوصله، عشان ما تنزلش النسخة القديمة."
    case YouTubeError.otherChannel(let name): "الفيديو على قناة «\(name)»، والمربوطة دلوقتي قناة تانية، فلسه هينزل في ميعاده. اربط «\(name)» من صفحة الحسابات وجرّب تاني، أو امسحه من YouTube Studio."
    case YouTubeError.expired: "الفيديو على يوتيوب، والربط انتهى، فلسه هينزل في ميعاده. اربط القناة تاني من صفحة الحسابات، أو امسحه من YouTube Studio."
    case is YouTubeError: "يوتيوب مش راضي يسيب الفيديو، فلسه هينزل في ميعاده. جرّب تاني بعد دقيقة، أو امسحه من YouTube Studio."
    case StoreError.notEditable: "الريل بدأ ينزل خلاص، فمش هينفع يتغير."
    case is ServiceError, is SecretError: "الخدمة مش راضية تسيب الريل، فمش هينفع يتغير دلوقتي. جرّب تاني بعد دقيقة، ولو اتكرر شغّلها تاني من صفحة الحسابات."
    case is CocoaError: "الحفظ مانفعش. جرّب مكان تاني."
    default: Failure.text(error)
    }
  }
}
