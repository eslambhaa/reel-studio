import ReelStudioCore
import SwiftUI

struct ReelsView: View {
  let model: AppModel

  var body: some View {
    HStack {
      PageHeader(Screen.reels.title)
      Spacer()
      NewReelButton(model: model)
    }
    if model.entries.isEmpty {
      Text("ريلزك هتظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.horizontal, 4)
    } else {
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)], alignment: .leading, spacing: 20
      ) {
        ForEach(model.entries) { entry in
          VStack(alignment: .leading, spacing: 6) {
            CoverTile(icon: 40, radius: 20, fill: .card).frame(height: 210)
            Text(entry.reel.title).font(.plex(15)).foregroundStyle(.token(.fg)).lineLimit(1).help(entry.reel.title)
            entry.status.badge
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
  }
}
