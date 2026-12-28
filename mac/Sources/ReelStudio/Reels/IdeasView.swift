import ReelStudioCore
import SwiftUI

/// Ideas for reels, each with a day or without one. A day puts it on the home page's week.
struct IdeasView: View {
  let model: AppModel
  let store: ReelStore
  private let secrets = SecretStore()
  @State private var title = ""
  @State private var hasKey = false
  @State private var suggested: [String] = []
  @State private var failure: String?
  @State private var isWorking = false

  var body: some View {
    if let failure { WarningRow(text: failure, isBad: true) }
    Card("فكرة جديدة", .add) {
      HStack(spacing: 12) {
        LabeledField(title: "الفكرة", text: $title, prompt: "مثلًا: 3 أخطاء في الإضاءة", hidesTitle: true)
        Button("ضيفها") { add(title) }.buttonStyle(PrimaryButton()).disabled(title.allSatisfy(\.isWhitespace))
      }
      if hasKey {
        HStack(spacing: 12) {
          Button(suggested.isEmpty ? "اقترح أفكار من اللي نجح" : "اقترح غيرهم") { suggest() }.buttonStyle(QuietButton())
          if isWorking { ProgressView().controlSize(.small).accessibilityLabel("بنفكّر في أفكار") }
          Note("أول سطر من كابشن أحسن ريلزك، وأفكارك، بيتبعتوا لجوجل.")
        }
        ForEach(suggested, id: \.self) { idea in
          HStack {
            Text(idea).font(.plex(15))
            Spacer()
            Button("خدها") { add(idea) }.buttonStyle(QuietButton()).accessibilityLabel("ضيف الفكرة: \(idea)")
          }
        }
      }
    }
    .disabled(isWorking)
    .task { hasKey = (try? secrets.get(.ai)) != nil }
    Card("أفكارك", .edit) {
      if model.ideas.isEmpty {
        Text("اكتب أي فكرة تيجي في بالك، وحدد لها يوم لو عايز. هتلاقيها في أسبوعك في الرئيسية.")
          .font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
      }
      ForEach(model.ideas) { idea in
        if idea.id != model.ideas.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
        row(idea)
      }
    }
  }

  private func row(_ idea: Idea) -> some View {
    HStack(spacing: 12) {
      Button {
        change(idea) { $0.isDone.toggle() }
      } label: {
        IconView(.check, size: 18).foregroundStyle(.token(idea.isDone ? .goodInk : .muted)).opacity(idea.isDone ? 1 : 0.35)
          .frame(width: 32, height: 32).background(.token(idea.isDone ? .good : .fill), in: .circle).frame(width: 44, height: 44).contentShape(.rect)
      }
      .buttonStyle(.bare(12)).accessibilityLabel(idea.isDone ? "رجّعها: \(idea.title)" : "خلصت: \(idea.title)")
      Text(idea.title).font(.plex(15)).strikethrough(idea.isDone).foregroundStyle(.token(idea.isDone ? .muted : .fg))
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if !idea.isDone {
        Menu(idea.day.map(Self.dayName) ?? "من غير يوم") {
          ForEach(Self.nextDays(), id: \.self) { date in
            Button(ArabicDate.day(date)) { change(idea) { $0.day = Idea.name(of: date) } }
          }
          Divider()
          Button("من غير يوم") { change(idea) { $0.day = nil } }
        }
        .fixedSize().font(.plex(15)).accessibilityLabel("يوم الفكرة: \(idea.title)")
        Button("ابدأ الريل") {
          Task { if await !model.startReel(from: idea) { failure = "عندك ريل جديد لسه ما اتحفظش. احفظه الأول، وبعدها ابدأ من الفكرة دي." } }
        }.buttonStyle(QuietButton())
          .accessibilityLabel("ابدأ ريل من: \(idea.title)")
      }
      Button {
        act { try await store.deleteIdea(idea.id) }
      } label: {
        IconView(.trash, size: 18).frame(width: 44, height: 44).contentShape(.rect)
      }
      .buttonStyle(.bare(12)).help("امسح الفكرة").accessibilityLabel("امسح الفكرة: \(idea.title)")
    }
    .frame(minHeight: 52)
  }

  private static func nextDays() -> [Date] {
    let today = Calendar.current.startOfDay(for: .now)
    return (0..<14).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
  }

  static func dayName(_ name: String) -> String {
    let parts = name.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return name }
    return ArabicDate.day(date)
  }

  private func add(_ text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    act { try await store.save(Idea(title: text)) }
    suggested.removeAll { $0 == text }
    if title.trimmingCharacters(in: .whitespacesAndNewlines) == text { title = "" }
  }

  private func change(_ idea: Idea, _ edit: (inout Idea) -> Void) {
    var idea = idea
    edit(&idea)
    act { [idea] in try await store.save(idea) }
  }

  private func act(_ work: @escaping () async throws -> Void) {
    Task {
      do {
        try await work()
        failure = nil
      } catch { failure = Failure.text(error) }
      await model.load()
    }
  }

  private func suggest() {
    guard let key = try? secrets.get(.ai) else { return }
    let best = Audit(model.numbers, now: model.now).top.map(\.title)
    (failure, isWorking) = (nil, true)
    Task {
      do { suggested = try await CaptionWriter(key: key).ideas(best: best.isEmpty ? model.reels.prefix(10).map(\.title) : best, have: model.ideas.map(\.title)) } catch {
        failure = Failure.caption(error)
      }
      isWorking = false
    }
  }
}
