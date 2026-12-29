import ReelStudioCore
import SwiftUI

/// The four numbers, and the chosen one day by day.
struct HomeResults: View {
  let model: AppModel
  private static let order: [StatsMetric] = [.views, .followers, .comments, .files]
  @State private var metric = StatsMetric.views
  @State private var period = Stats.Period.week

  var body: some View {
    let stats = Stats(model.numbers, files: model.filesSent, period: period, now: model.now)
    // Before the first numbers it would only be an empty frame.
    if StatsMetric.allCases.contains(where: { $0.series(stats).total != nil }) {
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          ForEach(Self.order, id: \.self) { choice in
            if choice != .views { Rectangle().fill(.token(.border)).frame(width: 1) }
            tile(choice, choice.series(stats))
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        Rectangle().fill(.token(.border)).frame(height: 1)
        chart(metric.series(stats)).padding(20)
      }
      .foregroundStyle(.token(.fg)).background(.token(.card)).clipShape(.rect(cornerRadius: 22))
      .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.token(.border)).allowsHitTesting(false) }
    }
  }

  private func tile(_ choice: StatsMetric, _ series: Stats.Series) -> some View {
    let isOn = choice == metric
    return Button {
      metric = choice
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(choice.title).font(.plex(13)).foregroundStyle(.token(isOn ? .fg : .muted)).lineLimit(1)
        HStack(spacing: 8) {
          Text(series.total?.shown ?? "—").font(.plex(isOn ? 34 : 24, .semibold)).lineLimit(1).minimumScaleFactor(0.6)
          if let percent = series.percent, percent != 0 { TrendChip(percent: percent) }
        }
        .frame(height: 46)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 18).padding(.vertical, 12)
      .background(.token(isOn ? .fill : .card)).contentShape(.rect)
    }
    .buttonStyle(.bare(12))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(choice.title): \(series.total?.shown ?? "مش متاح")، \(series.comparison)")
    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
  }

  private func chart(_ series: Stats.Series) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Text("\(metric.title) كل يوم").font(.plex(15, .semibold)).accessibilityAddTraits(.isHeader)
        if series.points.contains(where: { $0.before != nil }) {
          Text("المنقّط: \(period == .week ? "الأسبوع" : "الشهر") اللي قبله").font(.plex(13)).foregroundStyle(.token(.muted))
        }
        Spacer(minLength: 0)
        Button("كل التحليلات") { Task { await model.show(.stats) } }.buttonStyle(.bare(12)).font(.plex(13)).foregroundStyle(.token(.muted))
        Choices(options: [Stats.Period.week, .month], choice: $period, title: \.title, isSmall: true)
      }
      if series.total == nil {
        Text(StatsView.nothing(metric, model.numbersProblem)).font(.plex(15)).foregroundStyle(.token(.muted))
          .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: 120)
      } else {
        TrendChart(series: series, name: metric.title, height: 220)
      }
    }
  }
}

/// The last reel, or the best one this week, on every platform it went out on.
struct ReelResultCard: View {
  let model: AppModel
  let results: [ReelResult]
  @State private var isBest = false

  var body: some View {
    let best = ReelResult.best(of: results, in: Stats(model.numbers, files: [], period: .week, now: model.now))
    VStack(alignment: .leading, spacing: 14) {
      if best == nil {
        Text("آخر ريل").font(.plex(18, .semibold)).accessibilityAddTraits(.isHeader)
      } else {
        Choices(options: [false, true], choice: $isBest, title: { $0 ? "أحسن ريل الأسبوع ده" : "آخر ريل" }, isSmall: true)
      }
      if let result = isBest ? best ?? results.first : results.first { about(result) }
    }
    .foregroundStyle(.token(.fg)).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
  }

  private func about(_ result: ReelResult) -> some View {
    let entry = model.entries.first { $0.id == result.entry }
    let rule = model.replies.rules.first { rule in result.mediaIDs.contains { rule.mediaIDs.contains($0) || rule.pageIDs.contains($0) } }
    return HStack(alignment: .top, spacing: 16) {
      CoverTile(picture: entry.flatMap { model.library?.media.picture(of: $0.reel) }, icon: 30, radius: 14).frame(width: 100, height: 158)
      VStack(alignment: .leading, spacing: 8) {
        VStack(alignment: .leading, spacing: 0) {
          Text(result.title.isEmpty ? "ريل من غير كابشن" : result.title).font(.plex(15, .semibold)).lineLimit(2)
          Text("نزل \(ArabicDate.text(result.out, now: model.now))").font(.plex(13)).foregroundStyle(.token(.muted))
        }
        HStack(alignment: .top, spacing: 20) {
          number(result.views, "مشاهدة")
          number(result.comments, "كومنت")
          if let rule { number(Journey(model.recentReplies, period: .quarter, now: model.now).files[rule.id] ?? 0, "وصلهم الملف") }
        }
        if result.places.count > 1 {
          Text(result.places.map { "\($0.platform.title) \($0.views?.shown ?? "—")" }.joined(separator: "، "))
            .font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
        }
        if let times = result.times(model.numbers, now: model.now) {
          Text("\(times.timesUsual) من المعتاد عندك").font(.plex(13)).foregroundStyle(.token(times >= 1.1 ? .goodInk : .muted))
            .padding(.horizontal, 12).padding(.vertical, 3).background(.token(times >= 1.1 ? .good : .fill), in: .capsule)
        }
      }
      Spacer(minLength: 0)
    }
  }

  private func number(_ count: Int?, _ what: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(count?.shown ?? "—").font(.plex(20, .semibold)).lineLimit(1)
      Text(what).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1)
    }
    .accessibilityElement(children: .combine)
  }
}
