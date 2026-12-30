import ReelStudioCore
import SwiftUI

struct HomeView: View {
  let model: AppModel

  var body: some View {
    let now = model.now
    HStack(spacing: 12) {
      PageHeader(Screen.home.title, ArabicDate.day(now))
      Spacer()
      if model.replies.state.isConnected {
        Button("رد جديد") {
          if model.replies.form == nil { model.replies.form = RuleForm(forNewest: true) }
          Task { await model.show(.replies) }
        }
        .buttonStyle(QuietButton())
      }
      if !model.entries.isEmpty { NewReelButton(model: model) }
    }
    .task { await model.loadNumbers() }
    UpdateRow(model: model)
    SetupCard(model: model)
    HomeAlerts(model: model)
    if !model.replies.rules.isEmpty { TodayRow(model: model) }
    HomeResults(model: model)
    if model.entries.isEmpty {
      // Reels that went out without the app have results too.
      if let last = model.home?.last { ReelResultCard(model: model, last: last, best: model.home?.best) }
      EmptyHomeView(model: model)
    } else {
      let summary = HomeSummary(reels: model.reels, posts: model.posts, now: now)
      let week = summary.week(now: now)
      if let last = model.home?.last {
        Columns(ratio: 1) {
          ReelResultCard(model: model, last: last, best: model.home?.best)
          NextCard(model: model, summary: summary)
        }
      } else {
        NextCard(model: model, summary: summary)
      }
      let hasIdea = model.ideas.contains { idea in !idea.isDone && week.contains { Idea.name(of: $0.date) == idea.day } }
      if hasIdea || week.contains(where: { !$0.reels.isEmpty }) { Card("الـ 7 أيام الجاية", .calendar) { Week(model: model, days: week) } }
    }
  }
}

/// What stops reels or replies, each with its way out. Silent stops are how a customer loses people.
private struct HomeAlerts: View {
  let model: AppModel

  var body: some View {
    let problems = Set(model.publisher.problems.values).union(model.publisher.youTubeProblems.values).sorted { $0.text < $1.text }
    ForEach(problems, id: \.self) { problem in
      HStack(spacing: 12) {
        WarningRow(text: problem.text)
        if problem.isAboutAccounts { Button("افتح الحسابات") { Task { await model.show(.accounts) } }.buttonStyle(QuietButton()) }
      }
    }
    let replies = model.replies
    if !replies.rules.isEmpty, !replies.state.isCalm || replies.hasNewerService { RepliesStatus(model: model) }
  }
}

extension Replies.State {
  /// Nothing to tell beyond the badge.
  fileprivate var isCalm: Bool {
    switch self {
    case .loading, .working: true
    default: false
    }
  }
}

/// Since midnight.
private struct TodayRow: View {
  let model: AppModel

  var body: some View {
    let today = Today(model.recentReplies, now: model.now)
    let words = model.replies.state.words(now: model.now)
    HStack(spacing: 26) {
      Text("النهارده").font(.plex(15, .semibold)).accessibilityAddTraits(.isHeader)
      if let comments = model.home?.commentsToday { number(comments, "كومنت جديد") }
      number(today.replies, "رد اتبعت")
      number(today.files, "ملف وصل")
      Spacer(minLength: 0)
      if model.replies.state.isCalm {
        Button { Task { await model.show(.replies) } } label: { words.badge }.buttonStyle(.bare(999)).help(words.detail).accessibilityLabel("\(words.title). افتح الردود")
      }
    }
    .foregroundStyle(.token(.fg)).padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).card()
  }

  private func number(_ count: Int, _ what: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(count.shown).font(.plex(18, .semibold))
      Text(what).font(.plex(15)).foregroundStyle(.token(.muted))
    }
    .accessibilityElement(children: .combine)
  }
}

/// What is waiting and what is coming. When there is nothing, what would be good to do.
private struct NextCard: View {
  let model: AppModel
  let summary: HomeSummary

  var body: some View {
    let stories = !model.storiesToShare.isEmpty
    if summary.upcoming.isEmpty && summary.needsYou.isEmpty && !stories {
      Card("خطوتك الجاية", .calendar) {
        step("مفيش ريل مجدول", model.bestTime.verdict == .clear ? model.bestTime.when.map { "ريلزك بتجيب أكتر \($0)" } : nil) {
          Button("جدول ريل") { Task { await model.show(.newReel) } }
        }
        let drafts = model.entries.filter { $0.status == .draft }
        if let draft = drafts.first {
          Rectangle().fill(.token(.border)).frame(height: 1)
          step(drafts.count == 1 ? "عندك مسودة ما خلصتش" : "عندك \(drafts.count) مسودات ما خلصوش", draft.reel.title) {
            Button("كمّل") { Task { await model.show(.reel(draft.id)) } }.accessibilityLabel("كمّل \(draft.reel.title)")
          }
        }
      }
    } else {
      Card("اللي جاي", .calendar) {
        StoryRows(model: model)
        // What waits for the user first: nothing else moves it.
        PostRows(model: model, items: summary.needsYou)
        if !summary.needsYou.isEmpty && !summary.upcoming.isEmpty { Rectangle().fill(.token(.border)).frame(height: 1) }
        PostRows(model: model, items: summary.upcoming)
        if let waiting = summary.needsYou.first(where: { $0.status == .awaitingApproval }) {
          Button("راجع ووافق") { Task { await model.show(.reel(waiting.reel.id)) } }.buttonStyle(QuietButton())
        }
      }
    }
  }

  private func step(_ title: String, _ detail: String?, @ViewBuilder button: () -> some View) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.plex(15))
        if let detail { Text(detail).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(2) }
      }
      Spacer(minLength: 0)
      button().buttonStyle(QuietButton())
    }
    .frame(minHeight: 60)
  }
}

private struct PostRows: View {
  static let limit = 3
  let model: AppModel
  let items: [HomeSummary.Item]

  var body: some View {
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
