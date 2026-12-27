import ReelStudioCore
import SwiftUI

/// Another caption for one platform. Without one, it gets the same as the others.
struct OtherCaptions: View {
  @Binding var draft: ReelDraft
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    let chosen = Platform.allCases.filter(draft.platforms.contains)
    ForEach(chosen.filter { draft.reel.captions[$0] != nil }, id: \.self) { platform in
      VStack(alignment: .leading, spacing: 6) {
        LabeledField(title: "كابشن \(platform.title)", text: text(platform), prompt: "لو فاضي، هينزل بالكابشن اللي فوق", lines: 3)
        if isEnabled {
          Button("نفس الكابشن اللي فوق") { draft.reel.captions[platform] = nil }.buttonStyle(QuietButton())
            .accessibilityLabel("خلّي \(platform.title) ياخد نفس الكابشن")
        }
      }
    }
    let same = chosen.filter { draft.reel.captions[$0] == nil }
    if isEnabled && chosen.count > 1 && !same.isEmpty {
      HStack(spacing: 8) {
        Text("كابشن مختلف لـ").font(.plex(13)).foregroundStyle(.token(.muted))
        ForEach(same, id: \.self) { platform in
          Button {
            draft.reel.captions[platform] = draft.reel.caption
          } label: {
            HStack(spacing: 6) {
              IconView(platform.icon, size: 18)
              Text(platform.title)
            }
          }
          .buttonStyle(QuietButton())
        }
      }
    }
  }

  private func text(_ platform: Platform) -> Binding<String> {
    Binding(get: { draft.reel.captions[platform] ?? "" }, set: { draft.reel.captions[platform] = $0 })
  }
}
