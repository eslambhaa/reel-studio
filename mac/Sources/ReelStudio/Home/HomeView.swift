import ReelStudioCore
import SwiftUI

struct HomeView: View {
  let model: AppModel

  var body: some View {
    let now = model.now
    HStack {
      PageHeader(Screen.home.title, ArabicDate.day(now))
      Spacer()
      if !model.entries.isEmpty { NewReelButton(model: model) }
    }
    if model.entries.isEmpty {
      EmptyHomeView(model: model)
    } else {
      let summary = HomeSummary(reels: model.reels, posts: model.posts, now: now)
      Columns {
        Card("اللي جاي", .calendar) { PostRows(items: summary.upcoming, now: now, empty: "مفيش ريلز مجدولة.") }
        Card("محتاجك", .bell) { PostRows(items: summary.needsYou, now: now, empty: "مفيش حاجة مستنياك.") }
      }
      Card("الـ 7 أيام الجاية", .calendar) { Week(days: summary.week(now: now)) }
    }
  }
}

private struct PostRows: View {
  let items: [HomeSummary.Item]
  let now: Date
  let empty: String

  var body: some View {
    if items.isEmpty { Text(empty).font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8) }
    VStack(spacing: 0) {
      ForEach(items) { item in
        if item.id != items.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
        HStack(spacing: 12) {
          CoverTile().frame(width: 34, height: 46)
          VStack(alignment: .leading, spacing: 0) {
            Text(item.reel.title).font(.plex(15)).lineLimit(1).help(item.reel.title)
            Text(detail(item.post)).font(.plex(13)).foregroundStyle(.token(.muted))
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 0)
          item.post.status.badge
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
      }
    }
  }

  private func detail(_ post: Post) -> String {
    [post.platform.title, post.scheduledAt.map { ArabicDate.text($0, now: now) }].compactMap(\.self).joined(
      separator: "، ")
  }
}

private struct Week: View {
  let days: [HomeSummary.Day]

  var body: some View {
    HStack(spacing: 8) {
      ForEach(days) { day in
        VStack(alignment: .leading, spacing: 4) {
          Text(ArabicDate.weekday(day.date)).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1)
          HStack(spacing: 4) {
            ForEach(day.reels.prefix(3)) { reel in
              CoverTile(icon: 22, fill: .info, ink: .infoInk).help(reel.title)
            }
            if day.reels.count > 3 { Text("+\(day.reels.count - 3)").font(.plex(13)).foregroundStyle(.token(.muted)) }
          }
          .padding(4)
          .frame(maxWidth: .infinity, alignment: .leading)
          .frame(height: 96)
          .background(.token(.fill), in: .rect(cornerRadius: 14))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
          "\(ArabicDate.day(day.date)): \(day.reels.isEmpty ? "فاضي" : day.reels.map(\.title).joined(separator: "، "))")
      }
    }
  }
}
