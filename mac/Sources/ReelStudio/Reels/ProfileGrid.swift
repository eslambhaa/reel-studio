import ReelStudioCore
import SwiftUI

/// The account's page as people will see it: the newest first, three in a row.
struct ProfileGrid: View {
  let model: AppModel

  static func order(_ entries: [ReelEntry]) -> [(entry: ReelEntry, post: Post)] {
    let shown: [PostStatus] = [.awaitingApproval, .scheduled, .publishing, .published]
    return entries.compactMap { entry in
      entry.posts.first { $0.platform == .instagram && shown.contains($0.status) && $0.scheduledAt != nil }.map { (entry, $0) }
    }.sorted { date($0.1) > date($1.1) }
  }

  private static func date(_ post: Post) -> Date { post.delivery.publishedAt ?? post.scheduledAt ?? .distantPast }

  var body: some View {
    let items = Self.order(model.entries)
    if items.isEmpty {
      Text("الريلز اللي ليها ميعاد على إنستجرام هتترتب هنا زي ما هتبان في بروفايلك.")
        .font(.plex(15)).foregroundStyle(.token(.muted)).padding(.horizontal, 4)
    } else {
      Note("الأحدث فوق، زي ما هيبان في بروفايلك. اللي عليه ساعة لسه ما نزلش. المنشورات اللي نزّلتها من بره التطبيق مش هنا.")
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(150), spacing: 3), count: 3), spacing: 3) {
        ForEach(items, id: \.entry.id) { item in
          Button {
            Task { await model.show(.reel(item.entry.id)) }
          } label: {
            CoverTile(picture: model.library?.media.picture(of: item.entry.reel), icon: 30, radius: 0)
              .frame(width: 150, height: 200)
              .overlay(alignment: .topLeading) {
                if item.post.status != .published {
                  IconView(.clock, size: 16).foregroundStyle(.white).padding(5).background(.black.opacity(0.55), in: .circle).padding(6)
                }
              }
          }
          .buttonStyle(.bare(0)).help(item.entry.reel.title)
          .accessibilityLabel("\(item.entry.reel.title)، \(item.post.scheduledAt.map { ArabicDate.text($0, now: model.now) } ?? "")")
        }
      }
      .clipShape(.rect(cornerRadius: 18))
      .padding(12).card()
      .frame(maxWidth: .infinity)
    }
  }
}
