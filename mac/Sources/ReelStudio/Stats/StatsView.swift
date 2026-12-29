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
    case .all: "كل الوقت"
    }
  }
}

/// The numbers on this page, one at a time in the chart.
enum StatsMetric: CaseIterable {
  case views, comments, files, followers

  var title: String {
    switch self {
    case .views: "المشاهدات"
    case .comments: "الكومنتات والردود"
    case .files: "ملفات وصلت"
    case .followers: "صافي المتابعين"
    }
  }

  func series(_ stats: Stats) -> Stats.Series {
    switch self {
    case .views: stats.views
    case .comments: stats.comments
    case .files: stats.files
    case .followers: stats.followers
    }
  }
}

extension Stats.Series {
  /// "زيادة 12%", or why there is nothing to compare with.
  var comparison: String {
    guard total != nil else { return "مش متاح" }
    guard let totalBefore else { return "لسه مفيش مقارنة كاملة" }
    guard let change else { return "الفترة اللي قبلها: \(totalBefore.shown)" }
    let percent = Int((change * 100).rounded())
    return percent == 0 ? "زي الفترة اللي قبلها" : percent > 0 ? "زيادة \(percent)%" : "أقل \(-percent)%"
  }
  /// For the chip beside the number. nil when there is nothing fair to say.
  var percent: Int? { change.map { Int(($0 * 100).rounded()) } }
  /// Under the number.
  var beforeText: String { total != nil && totalBefore != nil ? "\(totalBefore!.shown) في الفترة اللي قبلها" : comparison }
  /// "27 نوفمبر - 26 ديسمبر"
  var days: String {
    guard let first = points.first, let last = points.last else { return "" }
    return "\(ArabicDate.short(first.date)) - \(ArabicDate.short(last.date))"
  }
}

extension Int {
  /// 12,500
  var shown: String { formatted(.number.locale(.western)) }
  /// 12K, for the side of a chart.
  var short: String { formatted(.number.notation(.compactName).locale(Locale(identifier: "en"))) }
}

struct StatsView: View {
  let model: AppModel
  @State private var period = Stats.Period.month
  @State private var platform: Platform?
  @State private var metric = StatsMetric.views

  /// Followers, files, and the way to them are Instagram's.
  private var isOther: Bool { ![nil, .instagram].contains(platform) }

  var body: some View {
    let stats = Stats(model.numbers, files: model.filesSent, period: period, platform: platform, now: model.now)
    let journey = Journey(isOther ? [] : model.recentReplies, period: period, now: model.now)
    HStack(spacing: 12) {
      PageHeader(Screen.stats.title, "لحد امبارح. الأرقام بتتسجل كل يوم من خدمتك، حتى والجهاز مقفول.")
      Spacer()
      let measured = Platform.allCases.filter { platform in model.numbers.media.contains { $0.platform == platform } }
      if measured.count > 1 {
        Choices(options: [nil] + measured.map(Optional.some), choice: $platform) { $0?.title ?? "الكل" }
      }
      Choices(options: Stats.Period.allCases, choice: $period, title: \.title)
    }
    TotalsCard(totals: Totals(model.numbers), hasTikTok: model.posts.contains { $0.platform == .tiktok },
      lacksYouTube: model.publisher.lacksYouTubeHistory, lacksPage: model.numbersLackPage)
    HStack(spacing: 12) { ForEach(StatsMetric.allCases, id: \.self) { tile($0, stats) } }
      .fixedSize(horizontal: false, vertical: true)
    chart(metric.series(stats))
    if isOther {
      bestCard(stats, journey)
    } else {
      cards(stats, journey)
    }
    BestTimeCard(time: model.bestTime)
    if let online = OnlineHours(model.numbers.online ?? []) { OnlineCard(online: online) }
    AuditCard(audit: Audit(model.numbers, now: model.now))
    LabCard(model: model)
    Card("سجل النشر", .upload) { PublishHistory(model: model) }
      .task { await model.loadNumbers() }
  }

  private func cards(_ stats: Stats, _ journey: Journey) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 16) {
        bestCard(stats, journey).frame(minWidth: 520)
        JourneyCard(journey: journey).frame(minWidth: 320)
      }
      .fixedSize(horizontal: false, vertical: true)
      VStack(spacing: 16) {
        bestCard(stats, journey)
        JourneyCard(journey: journey)
      }
    }
  }

  private func tile(_ choice: StatsMetric, _ stats: Stats) -> some View {
    let series = choice.series(stats)
    let isOn = choice == metric
    return Button {
      metric = choice
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(choice.title).font(.plex(13)).foregroundStyle(.token(isOn ? .fg : .muted))
        HStack(spacing: 8) {
          Text(series.total?.shown ?? "—").font(.plex(28, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
          if let percent = series.percent, percent != 0 { TrendChip(percent: percent) }
        }
        Text(period == .all && series.total != nil ? "من أول تاريخ متاح" : series.beforeText).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(2).multilineTextAlignment(.leading)
      }
      .foregroundStyle(.token(.fg))
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(16)
      .background(.token(.card), in: .rect(cornerRadius: 18))
      .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.token(isOn ? .chart : .border), lineWidth: isOn ? 2 : 1) }
      .contentShape(.rect(cornerRadius: 18))
    }
    .buttonStyle(.bare(18))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(choice.title): \(series.total?.shown ?? "مش متاح")، \(series.comparison)")
    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
  }

  private func chart(_ series: Stats.Series) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 20) {
        Text("\(metric.title) كل يوم").font(.plex(18, .semibold)).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 0)
        if series.total != nil {
          key(series.days, dotted: false)
          if series.points.contains(where: { $0.before != nil }) {
            key(series.totalBefore.map { "الفترة اللي قبلها (\($0.shown))" } ?? "الفترة اللي قبلها", dotted: true)
          }
        }
      }
      .padding(.horizontal, 20)
      if series.total == nil {
        Text(Self.nothing(metric, model.numbersProblem, platform))
          .font(.plex(15)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
          .padding(.vertical, 24).padding(.horizontal, 20)
      } else {
        TrendChart(series: series, name: metric.title)
      }
    }
    .foregroundStyle(.token(.fg))
    .padding(.vertical, 20).frame(maxWidth: .infinity, alignment: .leading).card()
  }

  static func nothing(_ metric: StatsMetric, _ problem: AppModel.NumbersProblem?, _ platform: Platform? = nil) -> String {
    switch (metric, problem) {
    case (.files, _) where ![nil, .instagram].contains(platform): "الرقم ده من إنستجرام بس."
    case (_, .permission?) where ![nil, .instagram].contains(platform): "لسه مفيش أرقام من \(platform!.title). أول ما الخدمة تقيس يومين كاملين ورا بعض، الرسم هيظهر هنا."
    case (.files, _): "أول ما ملف يوصل لحد، الرسم هيبدأ من يومها."
    case (_, .oldService?): "خدمتك أقدم من الصفحة دي. شغّلها تاني من صفحة الحسابات عشان تبدأ تقيس."
    case (.views, .permission?): "إنستجرام مش سامح للتطبيق يشوف المشاهدات. ضيف صلاحية الأرقام (insights) لتطبيقك عند Meta، واربط من جديد."
    default: "لسه مفيش أرقام. أول ما الخدمة تقيس يومين كاملين ورا بعض، الرسم هيظهر هنا."
    }
  }

  private func key(_ title: String, dotted: Bool) -> some View {
    HStack(spacing: 6) {
      LineSample(dotted: dotted)
      Text(title).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1)
    }
    .accessibilityHidden(true)
  }

  private func bestCard(_ stats: Stats, _ journey: Journey) -> some View {
    Card(stats.best.first?.gained == nil && !stats.best.isEmpty ? "أكتر ريلز عليها تفاعل" : "أكتر ريلز اتشافت", .play) {
      if stats.best.isEmpty {
        Text("لما ريل يجيب مشاهدات في الفترة دي، هيظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
      } else {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
          GridRow {
            Text("الريل")
            Text("المشاهدات")
            Text("الكومنتات")
            Text("وصلهم الملف")
          }
          .font(.plex(13)).foregroundStyle(.token(.muted)).padding(.bottom, 6)
          ForEach(stats.best.prefix(5)) { item in
            Rectangle().fill(.token(.border)).frame(height: 1)
            GridRow {
              title(item)
              Text(item.gained?.shown ?? "مش متاح")
              Text((item.gained == nil ? item.comments : item.gainedComments)?.shown ?? "مش متاح")
              files(item, journey)
            }
            .font(.plex(15)).frame(minHeight: 46)
          }
        }
      }
    }
  }

  @ViewBuilder private func title(_ item: Stats.Best) -> some View {
    let text = Text("\(item.title) · \(item.media.platform.title)").lineLimit(1).frame(idealWidth: 180, maxWidth: .infinity, alignment: .leading)
    if let url = URL(string: item.media.permalink), url.scheme == "https" {
      Button { NSWorkspace.shared.open(url) } label: { text.contentShape(.rect) }
        .buttonStyle(.bare(8)).help("افتحه على \(item.media.platform.title)")
        .accessibilityLabel("\(item.title)، افتحه على \(item.media.platform.title)")
    } else {
      text
    }
  }

  @ViewBuilder private func files(_ item: Stats.Best, _ journey: Journey) -> some View {
    if item.media.platform != .instagram {
      Text("إنستجرام بس").foregroundStyle(.token(.muted))
    } else if let rule = model.replies.rules.first(where: { $0.mediaIDs.contains(item.media.id) }) {
      Text((journey.files[rule.id] ?? 0).shown)
    } else {
      Text("من غير كلمة").foregroundStyle(.token(.muted))
    }
  }
}

/// All the views and followers there are, whatever period is chosen under it.
private struct TotalsCard: View {
  let totals: Totals
  let hasTikTok: Bool
  let lacksYouTube, lacksPage: Bool

  var body: some View {
    if !totals.rows.isEmpty {
      Card("حساباتك دلوقتي", .stats) {
        Grid(alignment: .leading, horizontalSpacing: 44, verticalSpacing: 0) {
          GridRow {
            Text("المنصة")
            Text("المتابعين")
            Text("كل المشاهدات")
            Text("المنشورات")
          }
          .font(.plex(13)).foregroundStyle(.token(.muted)).padding(.bottom, 6)
          ForEach(totals.rows) { row($0.platform.title, $0.followers, $0.views, $0.posts) }
          if totals.rows.count > 1 {
            row("المجموع", totals.followers, totals.views, totals.rows.map(\.posts).reduce(0, +)).fontWeight(.semibold)
          }
        }
        if totals.rows.contains(where: { $0.platform == .youtube }) { Note("يوتيوب بيقرّب عدد المشتركين لأقرب 3 أرقام.") }
        if lacksYouTube { Note("تاريخ يوتيوب القديم ناقصه إذن. من الحسابات دوس «اربطه تاني» قدام يوتيوب، وشغّل خدمة الأرقام.") }
        if lacksPage { Note("تاريخ فيسبوك القديم ناقصه صلاحية read_insights. من الحسابات اربط الصفحة تاني وضيفها.") }
        if hasTikTok { Note("تيك توك مش هنا: بيطلب مراجعة للتطبيق قبل ما يدّي أرقامه.") }
      }
    }
  }

  @ViewBuilder private func row(_ name: String, _ followers: Int?, _ views: Int?, _ posts: Int) -> some View {
    Rectangle().fill(.token(.border)).frame(height: 1)
    GridRow {
      Text(name).frame(maxWidth: .infinity, alignment: .leading)
      Text(followers?.shown ?? "مش متاح")
      Text(views?.shown ?? "مش متاح")
      Text(posts.shown)
    }
    .font(.plex(15)).frame(minHeight: 42)
  }
}

/// Buttons of which one is chosen, in one capsule.
struct Choices<Value: Hashable>: View {
  let options: [Value]
  @Binding var choice: Value
  let title: (Value) -> String
  /// Where two of them share a line.
  var isSmall = false
  @Namespace private var selection

  var body: some View {
    HStack(spacing: 0) {
      ForEach(options, id: \.self) { option in
        Button {
          choice = option
        } label: {
          ChoiceLabel(selected: option == choice) { Text(title(option)).font(.plex(isSmall ? 13 : 15, $0)).fixedSize() }
            .padding(.horizontal, isSmall ? 10 : 16).frame(minHeight: 44)
            .matchedGeometryEffect(id: option, in: selection)
            .contentShape(.capsule)
        }
        .buttonStyle(.bare(999))
        .accessibilityAddTraits(option == choice ? .isSelected : [])
      }
    }
    .background { Capsule().fill(.token(.card)).matchedGeometryEffect(id: choice, in: selection, isSource: false) }
    .selectionMotion(choice)
    .padding(4)
    .background(.token(.fill), in: .capsule)
    .fixedSize()
  }
}

/// "↗ 18%". Up is good news; down is only said, not painted red.
struct TrendChip: View {
  let percent: Int

  var body: some View {
    HStack(spacing: 4) {
      Arrow(rises: percent >= 0).stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)).frame(width: 9, height: 9)
      Text("\(abs(percent))%").font(.plex(13, .semibold))
    }
    .environment(\.layoutDirection, .leftToRight)  // the way the chart goes
    .foregroundStyle(.token(percent > 0 ? .goodInk : .muted))
    .padding(.horizontal, 9).padding(.vertical, 2)
    .background(.token(percent > 0 ? .good : .fill), in: .capsule)
    .fixedSize()
  }

  private struct Arrow: Shape {
    let rises: Bool
    func path(in rect: CGRect) -> Path {
      let (from, to) = (rises ? rect.maxY : rect.minY, rises ? rect.minY : rect.maxY)
      return Path { path in
        path.move(to: CGPoint(x: rect.minX, y: from))
        path.addLine(to: CGPoint(x: rect.maxX, y: to))
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.25, y: to))
        path.addLine(to: CGPoint(x: rect.maxX, y: to))
        path.addLine(to: CGPoint(x: rect.maxX, y: to + (rises ? 1 : -1) * rect.height * 0.75))
      }
    }
  }
}

private struct LineSample: View {
  let dotted: Bool
  var body: some View {
    Line().stroke(style: dotted ? TrendChart.dots : TrendChart.solid)
      .foregroundStyle(.token(.chart)).opacity(dotted ? TrendChart.faint : 1).frame(width: 20, height: 3)
  }
}

/// This period as a line over a shade, and the one before it in dots. The day under the pointer says both numbers.
/// It goes from one edge of its card to the other, with the words inside: give it the whole width.
struct TrendChart: View {
  static let solid = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
  static let dots = StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 5])
  static let faint = 0.7
  /// Of the words, from the edge of the card.
  private static let inset: CGFloat = 20
  let series: Stats.Series
  let name: String
  var height: CGFloat = 280
  @State private var hovered: Date?
  @Environment(\.colorScheme) private var scheme
  @Environment(\.appTheme) private var theme

  /// A gradient takes plain colours only.
  private var shade: Color { Color(nsColor: .token(.chart, dark: scheme == .dark, theme: theme)) }

  var body: some View {
    Chart {
      // A day that was not measured breaks the line: it is not a day of zero.
      ForEach(Array(series.stretches(\.before).enumerated()), id: \.offset) { index, stretch in
        ForEach(stretch) { before($0, line: index, isAlone: stretch.count == 1) }
      }
      ForEach(Array(series.stretches(\.value).enumerated()), id: \.offset) { index, stretch in
        ForEach(stretch) { now($0, line: index, isAlone: stretch.count == 1) }
      }
      if let hovered { RuleMark(x: day(hovered)).foregroundStyle(.token(.border)).lineStyle(StrokeStyle(lineWidth: 1.5)) }
      if let point, let value = point.value {
        PointMark(x: day(point.date), y: .value(name, value)).foregroundStyle(.token(.card)).symbolSize(190)
        PointMark(x: day(point.date), y: .value(name, value)).foregroundStyle(.token(.chart)).symbolSize(90)
      }
    }
    .chartXSelection(value: Binding(get: { hovered }, set: { hovered = $0.flatMap { series.nearest(to: $0) } }))
    .chartXAxis {
      AxisMarks(values: series.ticks) { value in
        if let date = value.as(Date.self) {
          // The first and the last have half of their name outside.
          let edge: HorizontalEdge? = date == series.points.first?.date ? .leading : date == series.points.last?.date ? .trailing : nil
          AxisValueLabel(anchor: edge == .leading ? .topLeading : edge == .trailing ? .topTrailing : .top, collisionResolution: .disabled) {
            Text(ArabicDate.short(date)).font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize()
              .padding(.leading, edge == .leading ? Self.inset : 0).padding(.trailing, edge == .trailing ? Self.inset : 0)
          }
        }
      }
    }
    .chartXScale(domain: (series.points.first?.date ?? .now)...(series.points.last?.date ?? .now), range: .plotDimension(padding: 0))
    .chartYAxis {
      AxisMarks(preset: .inset, position: .leading, values: .automatic(desiredCount: 4)) { value in
        AxisGridLine().foregroundStyle(.token(.border))
        AxisValueLabel {
          // The lowest line needs no name, and the days are right under it.
          if let number = value.as(Int.self), number != 0 { Text(number.short).font(.plex(13)).foregroundStyle(.token(.muted)).padding(.leading, Self.inset - 4).offset(y: -9) }  // over its line, not on it
        }
      }
    }
    .chartOverlay { proxy in
      GeometryReader { place in
        if let point, let plot = proxy.plotFrame, let x = proxy.position(forX: point.date) {
          let frame = place[plot]
          let isLeft = x < frame.width / 2
          DayCard(point: point)
            .fixedSize()
            .alignmentGuide(.leading) { isLeft ? -(frame.minX + x + 14) : $0.width - (frame.minX + x - 14) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
      }
    }
    .frame(height: height).padding(.top, 12)  // the highest number is over its line
    .environment(\.layoutDirection, .leftToRight)  // time goes left to right, as in every chart people know
    .accessibilityLabel("رسم \(name)")
  }

  private var point: Stats.Series.Point? { series.points.first { $0.date == hovered } }
  private func day(_ date: Date) -> PlottableValue<Date> { .value("اليوم", date) }

  @ChartContentBuilder private func before(_ point: Stats.Series.Point, line: Int, isAlone: Bool) -> some ChartContent {
    LineMark(x: day(point.date), y: .value(name, point.before ?? 0), series: .value("خط", "before\(line)"))
      .foregroundStyle(.token(.chart).opacity(Self.faint)).lineStyle(Self.dots).interpolationMethod(.monotone)
      .accessibilityHidden(true)  // its numbers are for other days than the ones under them
    if isAlone { PointMark(x: day(point.date), y: .value(name, point.before ?? 0)).foregroundStyle(.token(.chart).opacity(Self.faint)).symbolSize(30) }
  }

  @ChartContentBuilder private func now(_ point: Stats.Series.Point, line: Int, isAlone: Bool) -> some ChartContent {
    let value = point.value ?? 0
    AreaMark(x: day(point.date), y: .value(name, value), series: .value("خط", "shade\(line)"))
      .foregroundStyle(.linearGradient(colors: [shade.opacity(0.22), shade.opacity(0.02)], startPoint: .top, endPoint: .bottom))
      .interpolationMethod(.monotone)
      .accessibilityHidden(true)
    LineMark(x: day(point.date), y: .value(name, value), series: .value("خط", "now\(line)"))
      .foregroundStyle(.token(.chart)).lineStyle(Self.solid).interpolationMethod(.monotone)
    if isAlone { PointMark(x: day(point.date), y: .value(name, value)).foregroundStyle(.token(.chart)).symbolSize(60) }
  }
}

/// The day under the pointer.
private struct DayCard: View {
  let point: Stats.Series.Point

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(ArabicDate.weekday(point.date, calendar: NumberDay.calendar) + " " + ArabicDate.short(point.date))
        .font(.plex(13)).foregroundStyle(.token(.muted))
      row("الفترة دي", point.value?.shown ?? "ما اتقاسش", dotted: false)
      if let before = point.before { row("اللي قبلها", before.shown, dotted: true) }
    }
    .padding(12)
    .background(.token(.card), in: .rect(cornerRadius: 12))
    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.token(.border)) }
    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    .environment(\.layoutDirection, .rightToLeft)
  }

  private func row(_ title: String, _ value: String, dotted: Bool) -> some View {
    HStack(spacing: 8) {
      LineSample(dotted: dotted)
      Text(title).font(.plex(13)).foregroundStyle(.token(.muted))
      Spacer(minLength: 24)
      Text(value).font(.plex(13, .semibold)).foregroundStyle(.token(.fg))
    }
  }
}

/// How many of those who wrote the word have the file.
private struct JourneyCard: View {
  let journey: Journey

  var body: some View {
    Card("من الكومنت للملف", .reply) {
      if journey.wrote == 0 {
        Text("أول ما حد يكتب كلمة من كلماتك، هتشوف هنا كام واحد وصله الملف.")
          .font(.plex(15)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
      } else {
        bar("كتبوا الكلمة", journey.wrote)
        bar("وصلتهم الرسالة", journey.messaged)
        bar("وصلهم الملف", journey.got)
        Note(journey.messaged > journey.got ? "\((journey.messaged - journey.got).shown) وصلتهم الرسالة ولسه ما كملوش." : journey.messaged == 0 ? "ولا رسالة وصلت. شوف حالة الردود في صفحة الحسابات." : "كل اللي وصلتهم الرسالة خدوا الملف.")
      }
    }
  }

  private func bar(_ title: String, _ count: Int) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(title).font(.plex(15))
        Spacer()
        Text(count.shown).font(.plex(15, .semibold))
      }
      GeometryReader { place in
        ZStack(alignment: .leading) {
          Capsule().fill(.token(.fill))
          Capsule().fill(.token(.chart)).frame(width: count == 0 ? 0 : max(12, place.size.width * Double(count) / Double(journey.wrote)))
        }
      }
      .frame(height: 12)
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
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
}

extension Stats.Series {
  /// Days in a row that were measured.
  func stretches(_ number: KeyPath<Point, Int?>) -> [[Point]] {
    points.reduce(into: [[]]) { all, point in
      if point[keyPath: number] == nil { all.append([]) } else { all[all.count - 1].append(point) }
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
