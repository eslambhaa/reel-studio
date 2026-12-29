import AppKit
import ReelStudioCore
import SwiftUI

/// Takes a reel that is out off the platforms, off the app, or both. Each is chosen, and nothing comes back.
struct DeleteSheet: View {
  let model: AppModel
  let entry: ReelEntry
  let library: Library
  /// Takes it out of the app. false: it did not work.
  let forget: () async -> Bool
  let close: () -> Void
  @State private var chosen: Set<Platform>
  @State private var leavesApp = false
  @State private var isWorking = false
  @State private var failures: [String] = []

  init(model: AppModel, entry: ReelEntry, library: Library, forget: @escaping () async -> Bool, close: @escaping () -> Void) {
    (self.model, self.entry, self.library, self.forget, self.close) = (model, entry, library, forget, close)
    _chosen = State(initialValue: Set(entry.posts.filter(\.canBeRemoved).map(\.platform)))
  }

  private var out: [Post] {
    entry.posts.filter { $0.status == .published && !$0.isRemoved }.sorted { $0.canBeRemoved && !$1.canBeRemoved }
  }
  private var going: [Post] { out.filter { $0.canBeRemoved && chosen.contains($0.platform) } }
  /// Something of it is still on its way.
  private var mustStay: Bool { entry.posts.contains { [.publishing, .unknown].contains($0.status) || ($0.status == .scheduled && $0.platform.isAutomatic) } }
  private var staysOut: Bool { out.count > going.count }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 2) {
        Text("تمسح «\(entry.reel.title)»؟").font(.plex(22, .semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
        Text("اللي هيتمسح من المنصات هيروح بمشاهداته وكومنتاته، ومش هينفع يرجع.").font(.plex(13)).foregroundStyle(.token(.muted))
      }
      ForEach(failures, id: \.self) { WarningRow(text: $0, isBad: true) }
      VStack(spacing: 0) {
        ForEach(out) { post in
          if post.canBeRemoved {
            SwitchRow(title: "امسحه من \(post.platform.title)", detail: "", isOn: $chosen[has: post.platform])
          } else {
            byHand(post)
          }
          Rectangle().fill(.token(.border)).frame(height: 1)
        }
        if mustStay {
          Note("مش هينفع يتشال من التطبيق دلوقتي: فيه منصة لسه ما خلصتش.").frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        } else {
          SwitchRow(
            title: going.isEmpty ? "شيله من التطبيق" : "شيله من التطبيق كمان",
            detail: "الرد التلقائي عليه هيقف، والفيديو هيروح لسلة المهملات.\(staysOut ? " اللي ما اتمسحش من المنصات هيفضل ظاهر للناس." : "")", isOn: $leavesApp)
        }
      }
      .disabled(isWorking)
      HStack(spacing: 12) {
        Button(isWorking ? "بيتمسح" : going.isEmpty ? "شيله من التطبيق" : "امسح نهائيًا") { Task { await go() } }
          .buttonStyle(PrimaryButton(isDanger: true)).disabled(isWorking || (going.isEmpty && !leavesApp))
        Button("إلغاء", action: close).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction).disabled(isWorking)
      }
    }
    .foregroundStyle(.token(.fg)).padding(24).frame(width: 540).background(.token(.card))
    .environment(\.layoutDirection, .rightToLeft)
    .interactiveDismissDisabled(isWorking)
  }

  private func byHand(_ post: Post) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 0) {
        Text("\(post.platform.title): امسحه بإيدك").font(.plex(15))
        Text("افتح الريل هناك، وامسحه من قايمته.").font(.plex(13)).foregroundStyle(.token(.muted))
      }
      Spacer(minLength: 0)
      if let url = post.place, url.scheme == "https" {
        Button("افتحه") { NSWorkspace.shared.open(url) }.buttonStyle(QuietButton()).accessibilityLabel("افتح الريل على \(post.platform.title)")
      }
    }
    .frame(minHeight: 60)
  }

  /// It leaves the app only after every platform let go of it: here is where another try starts.
  private func go() async {
    (isWorking, failures) = (true, [])
    defer { isWorking = false }
    for post in going {
      do { try await model.publisher.remove(post, in: library) } catch { failures.append(Failure.removing(error, from: post.platform)) }
    }
    if failures.isEmpty && leavesApp && !mustStay {
      guard await forget() else { return failures = ["الريل ما اتشالش من التطبيق. جرّب تاني."] }
    }
    // Its word is no longer answered there.
    await model.replies.refresh(in: library.store)
    await model.load()
    if failures.isEmpty { close() }
  }
}

extension Set {
  fileprivate subscript(has element: Element) -> Bool {
    get { contains(element) }
    set { if newValue { insert(element) } else { remove(element) } }
  }
}
