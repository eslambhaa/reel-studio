import AppKit
import Charts
import ReelStudioCore
import SwiftUI

extension Stats.Period {
  var title: String {
    switch self {
    case .week: "7 أيام"
    case .month: "30 يوم"
    case .quarter: "90 يوم"
    }
  }
}

/// The numbers on this page, one at a time in the chart.
enum StatsMetric: CaseIterable {
  case views, files, followers

  var title: String {
    switch self {
    case .views: "المشاهدات"
    case .files: "ملفات وصلت"
    case .followers: "متابعين جداد"
    }
  }

  func series(_ stats: Stats) -> Stats.Series {
    switch self {
    case .views: stats.views
    case .files: stats.files
    case .followers: stats.followers
    }
  }
}

extension Stats.Series {
  /// "زيادة 12%", or why there is nothing to compare with.
  var comparison: String {
    guard total != nil else { return "مش متاح" }
    guard let totalBefore else { return "لسه مفيش فترتين كاملين نقارنهم" }
    guard let change else { return "الفترة اللي قبلها: \(totalBefore.shown)" }
    let percent = Int((change * 100).rounded())
    return percent == 0 ? "زي الفترة اللي قبلها" : percent > 0 ? "زيادة \(percent)%" : "أقل \(-percent)%"
  }
}

extension Int {
  /// 12,500
  var shown: String { formatted(.number.locale(.western)) }
}

struct StatsView: View {
  let model: AppModel
  @State private var period = Stats.Period.month
  @State private var metric = StatsMetric.views
  @State private var hovered: Date?
  @Namespace private var selection

  var body: some View {
    let stats = Stats(model.numbers, files: model.filesSent, period: period, now: model.now)
    HStack {
      PageHeader(Screen.stats.title, "لحد امبارح. الأرقام بتتسجل كل يوم من خدمتك، حتى والجهاز مقفول.")
      Spacer()
      periods
    }
    Card(metric.title, .stats) {
      HStack(spacing: 12) { ForEach(StatsMetric.allCases, id: \.self) { tile($0, stats) } }
      chart(metric.series(stats))
    }
    Card(stats.best.first?.gained == nil && !stats.best.isEmpty ? "أكتر ريلز عليها تفاعل" : "أحسن الريلز في الفترة دي", .play) { best(stats) }
    Card("سجل النشر", .upload) { PublishHistory(model: model) }
      .task { await model.loadNumbers() }
  }

  private var periods: some View {
    HStack(spacing: 0) {
      ForEach(Stats.Period.allCases, id: \.self) { choice in
        Button {
          period = choice
        } label: {
          ChoiceLabel(selected: choice == period) { Text(choice.title).font(.plex(15, $0)) }
            .padding(.horizontal, 16).frame(minHeight: 44)
            .matchedGeometryEffect(id: choice, in: selection)
            .contentShape(.capsule)
        }
        .buttonStyle(.bare(999))
        .accessibilityAddTraits(choice == period ? .isSelected : [])
      }
    }
    .background { Capsule().fill(.token(.card)).matchedGeometryEffect(id: period, in: selection, isSource: false) }
    .selectionMotion(period)
    .padding(4)
    .background(.token(.fill), in: .capsule)
  }

  private func tile(_ choice: StatsMetric, _ stats: Stats) -> some View {
    let series = choice.series(stats)
    return Button {
      metric = choice
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(choice.title).font(.plex(13)).foregroundStyle(.token(.muted))
        Text(series.total?.shown ?? "—").font(.plex(28, .semibold))
        Text(series.comparison).font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .foregroundStyle(.token(.fg))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .background(.token(choice == metric ? .fill : .card), in: .rect(cornerRadius: 14))
      .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.border)) }
      .contentShape(.rect(cornerRadius: 14))
    }
    .buttonStyle(.bare(14))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(choice.title): \(series.total?.shown ?? "مش متاح")، \(series.comparison)")
    .accessibilityAddTraits(choice == metric ? [.isButton, .isSelected] : .isButton)
  }

  @ViewBuilder private func chart(_ series: Stats.Series) -> some View {
    if series.total == nil {
      Text(Self.nothing(metric, model.numbersProblem))
        .font(.plex(15)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 24)
    } else {
      let shown = series.points.first { $0.date == hovered }
      HStack(spacing: 16) {
        key("الفترة دي", dashed: false)
        if series.totalBefore != nil { key("اللي قبلها", dashed: true) }
        Spacer()
        Text(shown.map(detail) ?? "حرّك الماوس على الرسم عشان تشوف كل يوم").font(.plex(13)).foregroundStyle(.token(.fg))
      }
      Chart {
        ForEach(series.points) { beforeMark($0) }
        // A day that was not measured breaks the line: it is not a day of zero.
        ForEach(Array(series.stretches.enumerated()), id: \.offset) { index, stretch in
          ForEach(stretch) { nowMark($0, line: index, isAlone: stretch.count == 1) }
        }
        if let hovered { RuleMark(x: .value("اليوم", hovered, unit: .day, calendar: NumberDay.calendar)).foregroundStyle(.token(.border)) }
      }
      .chartXSelection(value: Binding(get: { hovered }, set: { hovered = $0.flatMap { series.nearest(to: $0) } }))
      .chartXAxis {
        AxisMarks(values: series.ticks) { value in
          AxisValueLabel {
            if let date = value.as(Date.self) {
              Text(ArabicDate.short(date)).font(.plex(13)).foregroundStyle(.token(.muted))
            }
          }
        }
      }
      .chartXScale(range: .plotDimension(startPadding: 12, endPadding: 36))  // room for the last day's name
      .chartYAxis {
        AxisMarks(values: .automatic(desiredCount: 4)) { value in
          AxisGridLine().foregroundStyle(.token(.border))
          AxisValueLabel {
            if let number = value.as(Int.self) { Text(number.shown).font(.plex(13)).foregroundStyle(.token(.muted)) }
          }
        }
      }
      .frame(height: 260)
      .environment(\.layoutDirection, .leftToRight)  // time goes left to right, as in every chart people know
      .accessibilityLabel("رسم \(metric.title)")
    }
  }

  @ChartContentBuilder private func beforeMark(_ point: Stats.Series.Point) -> some ChartContent {
    if let before = point.before {
      LineMark(x: .value("اليوم", point.date, unit: .day, calendar: NumberDay.calendar), y: .value("العدد", before), series: .value("خط", "before"))
        .foregroundStyle(.token(.muted)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
    }
  }

  @ChartContentBuilder private func nowMark(_ point: Stats.Series.Point, line: Int, isAlone: Bool) -> some ChartContent {
    let value = point.value ?? 0
    LineMark(x: .value("اليوم", point.date, unit: .day, calendar: NumberDay.calendar), y: .value("العدد", value), series: .value("خط", "now\(line)"))
      .foregroundStyle(.token(.infoInk)).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
    if isAlone || point.date == hovered {
      PointMark(x: .value("اليوم", point.date, unit: .day, calendar: NumberDay.calendar), y: .value("العدد", value))
        .foregroundStyle(.token(.infoInk)).symbolSize(60)
    }
  }

  static func nothing(_ metric: StatsMetric, _ problem: AppModel.NumbersProblem?) -> String {
    switch (metric, problem) {
    case (.files, _): "أول ما ملف يوصل لحد، الرسم هيبدأ من يومها."
    case (_, .oldService?): "خدمتك أقدم من الصفحة دي. شغّلها تاني من الإعدادات عشان تبدأ تقيس."
    case (.views, .permission?): "إنستجرام مش سامح للتطبيق يشوف المشاهدات. ضيف صلاحية الأرقام (insights) لتطبيقك عند Meta، واربط من جديد."
    default: "لسه مفيش أرقام. أول ما الخدمة تقيس يومين كاملين ورا بعض، الرسم هيظهر هنا."
    }
  }

  private func key(_ title: String, dashed: Bool) -> some View {
    HStack(spacing: 6) {
      Line().stroke(style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 4] : []))
        .foregroundStyle(.token(dashed ? .muted : .infoInk)).frame(width: 20, height: 2)
      Text(title).font(.plex(13)).foregroundStyle(.token(.muted))
    }
    .accessibilityHidden(true)
  }

  private func detail(_ point: Stats.Series.Point) -> String {
    let now = "\(ArabicDate.short(point.date)): \(point.value?.shown ?? "ما اتقاسش")"
    return point.before.map { "\(now)، وقبلها \($0.shown)" } ?? now
  }

  @ViewBuilder private func best(_ stats: Stats) -> some View {
    if stats.best.isEmpty {
      Text("لما ريل يجيب مشاهدات في الفترة دي، هيظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
    }
    ForEach(stats.best.prefix(5)) { item in
      if item.id != stats.best.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 0) {
          Text(item.title).font(.plex(15)).lineLimit(1)
          Text(item.detail).font(.plex(13)).foregroundStyle(.token(.muted))
        }
        .accessibilityElement(children: .combine)
        Spacer(minLength: 0)
        if let url = URL(string: item.media.permalink), url.scheme == "https" {
          Button("شوفه") { NSWorkspace.shared.open(url) }.buttonStyle(QuietButton()).accessibilityLabel("شوف \(item.title)")
        }
      }
      .frame(minHeight: 56)
    }
  }
}

private struct Line: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: CGPoint(x: rect.minX, y: rect.midY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
    }
  }
}

extension Stats.Best {
  var title: String {
    media.caption.split(whereSeparator: \.isNewline).first.map(String.init) ?? "ريل من غير كابشن"
  }
  var detail: String {
    [
      media.platform.title, gained.map { "+\($0.shown) مشاهدة" }, views.map { "الإجمالي \($0.shown)" }, likes.map { "\($0.shown) لايك" },
      comments.map { "\($0.shown) كومنت" },
    ].compactMap(\.self).joined(separator: "، ")
  }
}

extension Stats.Series {
  /// Days in a row that were measured.
  var stretches: [[Point]] {
    points.reduce(into: [[]]) { all, point in
      if point.value == nil { all.append([]) } else { all[all.count - 1].append(point) }
    }.filter { !$0.isEmpty }
  }

  /// Six days or so to name under the chart.
  var ticks: [Date] {
    let step = max(1, points.count / 6)
    return stride(from: points.count - 1, through: 0, by: -step).map { points[$0].date }.reversed()
  }

  func nearest(to date: Date) -> Date? {
    points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date
  }
}

/// What went out, or did not, newest first.
private struct PublishHistory: View {
  let model: AppModel

  var body: some View {
    let posts = model.history
    if posts.isEmpty {
      Text("كل ريل ينزل، أو يقف، هيتسجل هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
    }
    ForEach(posts.prefix(20), id: \.post.id) { item in
      if item.post.id != posts.first?.post.id { Rectangle().fill(.token(.border)).frame(height: 1) }
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 0) {
          Text(item.reel.title).font(.plex(15)).lineLimit(1)
          Text(
            item.post.failureText
              ?? [item.post.platform.title, item.date.map { ArabicDate.text($0, now: model.now) }].compactMap(\.self)
              .joined(separator: "، ")
          )
          .font(.plex(13)).foregroundStyle(.token(.muted))
        }
        .accessibilityElement(children: .combine)
        Spacer(minLength: 0)
        item.post.badge
        Button("افتح") { Task { await model.show(.reel(item.reel.id)) } }.buttonStyle(QuietButton())
          .accessibilityLabel("افتح \(item.reel.title)")
      }
      .frame(minHeight: 56)
    }
  }
}
