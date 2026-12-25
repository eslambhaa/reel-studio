import ReelStudioCore
import SwiftUI

struct ReelsView: View {
  let reels: [Reel]
  let posts: [Post]

  var body: some View {
    PageHeader(Screen.reels.title)
    if reels.isEmpty {
      Text("ريلزك هتظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.horizontal, 4)
    } else {
      let statuses = Dictionary(grouping: posts, by: \.reelID).mapValues { $0.map(\.status) }
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)], alignment: .leading, spacing: 20
      ) {
        ForEach(reels) { reel in
          VStack(alignment: .leading, spacing: 6) {
            CoverTile(icon: 40, radius: 20, fill: .card).frame(height: 210)
            Text(reel.title).font(.plex(15)).foregroundStyle(.token(.fg)).lineLimit(1).help(reel.title)
            PostStatus.leading(statuses[reel.id] ?? []).badge
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
  }
}
