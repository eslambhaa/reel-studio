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
  @State private var isSaving = false

  var body: some View {
    if let failure { WarningRow(text: failure, isBad: true) }
    if let step = model.publisher.steps[entry.id] {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text(step.text).font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .accessibilityElement(children: .combine)
    } else if let problem = model.publisher.problems[entry.id] {
      WarningRow(text: problem.text)
      if problem.isAboutAccounts {
        Button("افتح الإعدادات") { Task { await model.show(.settings) } }.buttonStyle(QuietButton())
      }
    }
    ForEach(entry.posts.sorted { $0.platform.title < $1.platform.title }) { post in
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(post.platform.title).font(.plex(15))
          Spacer()
          post.badge
          if let url = post.delivery.url {
            Button("شوفه") { NSWorkspace.shared.open(url) }.buttonStyle(QuietButton())
              .accessibilityLabel("شوف الريل على \(post.platform.title)")
          }
        }
        .frame(minHeight: 44)
        if let text = post.failureText { WarningRow(text: text, isBad: true) }
        actions(post)
      }
    }
    .disabled(isBusy)
  }

  @ViewBuilder private func actions(_ post: Post) -> some View {
    switch post.status {
    case .failed, .missed:
      Button("انشره دلوقتي على \(post.platform.title)") { act { try await library.store.retry(post.id, at: .now) } }
        .buttonStyle(QuietButton())
    case .unknown:
      Text("الرد ضاع في النص. افتح \(post.platform.title) وشوف الريل نزل ولا لأ، عشان ما ينزلش مرتين.")
        .font(.plex(13)).foregroundStyle(.token(.muted))
      HStack(spacing: 12) {
        Button("نزل") { act { try await model.publisher.settle(post, wasPublished: true, in: library) } }
        Button("مانزلش") { act { try await model.publisher.settle(post, wasPublished: false, in: library) } }
      }
      .buttonStyle(QuietButton())
    case .scheduled where post.platform == .tiktok: tiktok(post)
    default: EmptyView()
    }
  }

  @ViewBuilder private func tiktok(_ post: Post) -> some View {
    HStack(spacing: 12) {
      Button("احفظ الفيديو") { saveVideo() }
      Button("انسخ الكابشن") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.reel.caption, forType: .string)
      }
      Button("افتح تيك توك") {
        if let url = URL(string: "https://www.tiktok.com/tiktokstudio/upload") { NSWorkspace.shared.open(url) }
      }
    }
    .buttonStyle(QuietButton())
    Button("نزّلته على تيك توك") { act { try await library.store.postedByHand(post.id, at: .now) } }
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
  static func publishing(_ error: any Error) -> String {
    switch error {
    case ServiceError.offline: "مفيش نت، والريل متسلّم للخدمة. مش هينفع يتغير غير لما نوصلها، عشان ما تنزلش النسخة القديمة."
    case StoreError.notEditable: "الريل بدأ ينزل خلاص، فمش هينفع يتغير."
    case is ServiceError, is SecretError: "الخدمة مش راضية تسيب الريل، فمش هينفع يتغير دلوقتي. جرّب تاني بعد دقيقة، ولو اتكرر شغّلها تاني من الإعدادات."
    case is CocoaError: "الحفظ مانفعش. جرّب مكان تاني."
    default: Failure.text(error)
    }
  }
}
