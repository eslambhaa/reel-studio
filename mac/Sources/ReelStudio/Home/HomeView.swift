import ReelStudioCore
import SwiftUI

struct HomeView: View {
  let reels: [Reel]
  let posts: [Post]
  let now: Date

  var body: some View {
    if reels.isEmpty {
      EmptyHomeView()
    } else {
      let summary = HomeSummary(reels: reels, posts: posts, now: now)
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          PageTitle("حالة النشر", "اللي جاي، واللي محتاجك.")
          HStack(spacing: 12) {
            Tile("محتاجك", summary.needsYou.count, warns: true)
            Tile("جاي", summary.upcoming.count)
            Tile("ريلز منشورة", summary.publishedReels)
          }
          HStack(alignment: .top, spacing: 16) {
            PostList("محتاجك", summary.needsYou, now: now, empty: "مفيش حاجة مستنياك.")
            PostList("جاي", summary.upcoming, now: now, empty: "مفيش ريلز مجدولة.")
          }
        }
        .padding(EdgeInsets(top: 24, leading: 32, bottom: 24, trailing: 32))
      }
    }
  }
}

struct PageTitle: View {
  let title: String
  let subtitle: String

  init(_ title: String, _ subtitle: String) { (self.title, self.subtitle) = (title, subtitle) }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.plex(26, .medium)).foregroundStyle(.token(.fg)).accessibilityAddTraits(.isHeader)
      Text(subtitle).font(.plex(13)).foregroundStyle(.token(.muted))
    }
  }
}

private struct Tile: View {
  let title: String
  let value: Int
  let warns: Bool

  init(_ title: String, _ value: Int, warns: Bool = false) {
    (self.title, self.value, self.warns) = (title, value, warns)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.plex(12.5, .medium)).foregroundStyle(.token(.muted))
      Text(value, format: .number).font(.plex(26, .semibold)).foregroundStyle(.token(warns && value > 0 ? .warnInk : .fg))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(EdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20))
    .card()
    .accessibilityElement(children: .combine)
  }
}

private struct PostList: View {
  let title: String
  let items: [HomeSummary.Item]
  let now: Date
  let empty: String

  init(_ title: String, _ items: [HomeSummary.Item], now: Date, empty: String) {
    (self.title, self.items, self.now, self.empty) = (title, items, now, empty)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.plex(16, .semibold)).foregroundStyle(.token(.fg)).accessibilityAddTraits(.isHeader)
      if items.isEmpty {
        Text(empty).font(.plex(13)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
      }
      ForEach(items) { item in
        HStack(spacing: 10) {
          CoverTile()
          VStack(alignment: .leading, spacing: 0) {
            Text(item.reel.title).font(.plex(13.5, .medium)).foregroundStyle(.token(.fg)).lineLimit(1).help(
              item.reel.title)
            Text(detail(item.post)).font(.plex(12)).foregroundStyle(.token(.muted))
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 0)
          item.post.status.badge
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(20)
    .card()
  }

  private func detail(_ post: Post) -> String {
    [post.platform.title, post.scheduledAt.map { ArabicDate.text($0, now: now) }].compactMap(\.self).joined(
      separator: "، ")
  }
}
