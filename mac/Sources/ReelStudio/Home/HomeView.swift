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
    UpdateRow(model: model)
    SetupCard(model: model)
    if model.entries.isEmpty {
      EmptyHomeView(model: model)
    } else {
      let summary = HomeSummary(reels: model.reels, posts: model.posts, now: now)
      Columns {
        Card("اللي جاي", .calendar) { PostRows(model: model, items: summary.upcoming, empty: "مفيش ريلز مجدولة.") }
        Card("محتاجك", .bell) {
          StoryRows(model: model)
          if model.storiesToShare.isEmpty || !summary.needsYou.isEmpty {
            PostRows(model: model, items: summary.needsYou, empty: "مفيش حاجة مستنياك.")
          }
          if let waiting = summary.needsYou.first(where: { $0.status == .awaitingApproval }) {
            Button("راجع ووافق") { Task { await model.show(.reel(waiting.reel.id)) } }.buttonStyle(QuietButton())
          }
        }
      }
      ForEach(Array(Set(model.publisher.problems.values).union(model.publisher.youTubeProblems.values)).sorted { $0.text < $1.text }, id: \.self) { problem in
        WarningRow(text: problem.text)
      }
      // Silent stops are how a customer loses people, so it is on the first page.
      if !model.replies.rules.isEmpty { RepliesStatus(model: model) }
      Card("الـ 7 أيام الجاية", .calendar) { Week(model: model, days: summary.week(now: now)) }
    }
  }
}

private struct PostRows: View {
  static let limit = 5
  let model: AppModel
  let items: [HomeSummary.Item]
  let empty: String

  var body: some View {
    if items.isEmpty { Text(empty).font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8) }
    VStack(alignment: .leading, spacing: 0) {
      ForEach(items.prefix(Self.limit)) { item in
        if item.id != items.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
        Button {
          Task { await model.show(.reel(item.reel.id)) }
        } label: {
          HStack(spacing: 12) {
            CoverTile(picture: model.library?.media.picture(of: item.reel)).frame(width: 34, height: 46)
            VStack(alignment: .leading, spacing: 0) {
              Text(item.reel.title).font(.plex(15)).lineLimit(1)
              Text(detail(item)).font(.plex(13)).foregroundStyle(.token(.muted))
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            item.posts.badge
          }
          .padding(.vertical, 10)
          .contentShape(.rect)
        }
        .buttonStyle(.bare(10))
        .help(item.reel.title)
        .accessibilityElement(children: .combine)
      }
      if items.count > Self.limit {
        Text("وكمان \(items.count - Self.limit) في صفحة الريلز.")
          .font(.plex(13)).foregroundStyle(.token(.muted)).padding(.top, 6)
      }
    }
  }

  private func detail(_ item: HomeSummary.Item) -> String {
    [item.platforms.names, item.scheduledAt.map { ArabicDate.text($0, now: model.now) }].compactMap(\.self)
      .joined(separator: "، ")
  }
}

private struct Week: View {
  let model: AppModel
  let days: [HomeSummary.Day]

  var body: some View {
    HStack(spacing: 8) {
      ForEach(days) { day in
        VStack(alignment: .leading, spacing: 4) {
          Text(ArabicDate.weekday(day.date)).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1)
            .accessibilityLabel("\(ArabicDate.day(day.date))\(day.reels.isEmpty ? "، فاضي" : "")")
          HStack(spacing: 4) {
            ForEach(day.reels.prefix(3)) { reel in
              Button {
                Task { await model.show(.reel(reel.id)) }
              } label: {
                CoverTile(picture: model.library?.media.picture(of: reel), icon: 22, fill: .info, ink: .infoInk)
              }
              .buttonStyle(.bare(10)).help(reel.title).accessibilityLabel(reel.title)
            }
            if day.reels.count > 3 { Text("+\(day.reels.count - 3)").font(.plex(13)).foregroundStyle(.token(.muted)) }
          }
          .padding(4)
          .frame(maxWidth: .infinity, alignment: .leading)
          .frame(height: 96)
          .background(.token(.fill), in: .rect(cornerRadius: 14))
          ForEach(model.ideas.filter { !$0.isDone && $0.day == Idea.name(of: day.date) }.prefix(2)) { idea in
            Button {
              model.reelsWay = .ideas
              Task { await model.show(.reels) }
            } label: {
              Text(idea.title).font(.plex(12)).foregroundStyle(.token(.muted)).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.token(.border), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                .contentShape(.rect)
            }
            .buttonStyle(.bare(9)).help(idea.title).accessibilityLabel("فكرة: \(idea.title)")
          }
        }
        .frame(maxHeight: .infinity, alignment: .top)
      }
    }
  }
}
