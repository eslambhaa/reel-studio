import ReelStudioCore
import SwiftUI

extension ReelFilter {
  var title: String {
    switch self {
    case .all: "الكل"
    case .unfinished: "ناقص"
    case .problems: "أخطاء"
    }
  }
}

struct ReelsView: View {
  enum Way: CaseIterable {
    case list, profile, ideas
    var title: String { [.list: "الريلز", .profile: "شكل البروفايل", .ideas: "الأفكار"][self]! }
  }
  @Bindable var model: AppModel
  /// Those that were waiting when the button was pressed: what is listed is what gets approved.
  @State private var approving: Approving?
  private struct Approving: Identifiable {
    let id = UUID()
    let entries: [ReelEntry]
  }
  @State private var notApproved: [String] = []
  @State private var filter = ReelFilter.all

  var body: some View {
    HStack {
      PageHeader(Screen.reels.title)
      Spacer()
      NewReelButton(model: model)
    }
    // Here, because what asks for it goes away when a reel's time passes, and would take the typed titles with it.
    .sheet(item: $approving) { asked in
      ApproveSheet(model: model, entries: asked.entries) { titles in
        approving = nil
        if let titles { Task { notApproved = await model.approveAll(asked.entries, titles: titles) } }
      }
    }
    HStack {
      Choices(options: Way.allCases, choice: $model.reelsWay, title: \.title)
      Spacer()
      if model.reelsWay == .list && !model.entries.isEmpty {
        Menu(filter == .all ? "عرض الكل" : "عرض: \(filter.title)") {
          ForEach(ReelFilter.allCases, id: \.self) { choice in Button(choice.title) { filter = choice } }
        }
        .menuStyle(.borderlessButton).fixedSize().font(.plex(15)).padding(.horizontal, 4)
      }
    }
    switch model.reelsWay {
    case .list: list
    case .profile: ProfileGrid(model: model)
    case .ideas: if let store = model.library?.store { IdeasView(model: model, store: store) }
    }
  }

  /// Each is named with its time before the one button that approves them.
  @ViewBuilder private var waiting: some View {
    let ready = model.entries.filter { $0.status == .awaitingApproval && $0.draft.scheduledAt.map { $0 > model.now } ?? false }
      .sorted { $0.draft.scheduledAt! < $1.draft.scheduledAt! }
    if ready.count > 1 {
      HStack(spacing: 12) {
        IconView(.eye)
        Text("\(ready.count) ريلز مستنية موافقتك.").font(.plex(15, .semibold))
        Spacer()
        Button("وافق عليهم مرة واحدة") { approving = Approving(entries: ready) }.buttonStyle(PrimaryButton())
      }
      .foregroundStyle(.token(.fg)).padding(.horizontal, 20).padding(.vertical, 14).card()
    }
    ForEach(notApproved, id: \.self) { WarningRow(text: $0) }
  }

  @ViewBuilder private var list: some View {
    waiting
    if model.entries.isEmpty {
      Text("ريلزك هتظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.horizontal, 4)
    } else {
      let shown = model.entries.filter { filter.includes($0, now: model.now) }
      if shown.isEmpty {
        Text(filter == .problems ? "مفيش أخطاء." : "مفيش ريلز ناقصة.")
          .font(.plex(15)).foregroundStyle(.token(.muted)).padding(.horizontal, 4)
      }
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)], alignment: .leading, spacing: 20
      ) {
        ForEach(shown) { entry in
          Button {
            Task { await model.show(.reel(entry.id)) }
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              CoverTile(picture: model.library?.media.picture(of: entry.reel), icon: 40, radius: 20, fill: .card)
                .frame(height: 250)
              Text(entry.reel.title).font(.plex(15)).foregroundStyle(.token(.fg)).lineLimit(1)
              entry.posts.badge
            }
            .contentShape(.rect)
          }
          .buttonStyle(.bare(20))
          .help(entry.reel.title)
          .accessibilityLabel("\(entry.reel.title)، \(entry.posts.badge.text)")
        }
      }
    }
  }
}

/// Everything that will go out, before the one button that lets it.
struct ApproveSheet: View {
  let model: AppModel
  let entries: [ReelEntry]
  /// The titles for YouTube, as corrected here. nil: not approved.
  let answer: ([UUID: String]?) -> Void
  @State private var titles: [UUID: String]

  init(model: AppModel, entries: [ReelEntry], answer: @escaping ([UUID: String]?) -> Void) {
    (self.model, self.entries, self.answer) = (model, entries, answer)
    let toYouTube = entries.filter { $0.draft.platforms.contains(.youtube) }
    _titles = State(initialValue: Dictionary(uniqueKeysWithValues: toYouTube.map { ($0.id, $0.reel.title) }))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("هتوافق على \(entries.count) ريلز").font(.plex(22, .semibold)).accessibilityAddTraits(.isHeader)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(entries) { entry in
            if entry.id != entries.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
            row(entry)
          }
        }
      }
      HStack(spacing: 12) {
        Button("وافق وجدولهم") { answer(titles.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }) }.buttonStyle(PrimaryButton())
          .disabled(hasBadTitle)
        Button("إلغاء") { answer(nil) }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
        if hasBadTitle { Text("فيه عنوان محتاج يتعدّل.").font(.plex(13)).foregroundStyle(.token(.warnInk)) }
      }
    }
    .foregroundStyle(.token(.fg)).padding(24).frame(width: 620, height: 560).background(.token(.card))
    .environment(\.layoutDirection, .rightToLeft)
  }

  private var hasBadTitle: Bool { titles.values.contains { YouTubeTitle.problem($0) != nil } }

  @ViewBuilder private func row(_ entry: ReelEntry) -> some View {
    if titles[entry.id] == nil {
      details(entry).accessibilityElement(children: .combine)
    } else {
      // Every field has the same name, so the row says which reel it is.
      details(entry).accessibilityElement(children: .contain).accessibilityLabel(entry.reel.title)
    }
  }

  private func details(_ entry: ReelEntry) -> some View {
    let reel = entry.reel
    let platforms = entry.draft.platforms
    return HStack(alignment: .top, spacing: 14) {
      CoverTile(picture: model.library?.media.picture(of: reel)).frame(width: 54, height: 76)
      VStack(alignment: .leading, spacing: 3) {
        if let title = titles[entry.id] {
          YouTubeTitleField(title: Binding(get: { title }, set: { titles[entry.id] = $0 }))
        } else {
          Text(reel.title).font(.plex(15, .semibold))
        }
        Text("\(platforms.names)، \(entry.draft.scheduledAt.map { ArabicDate.text($0, now: model.now) } ?? "")").font(.plex(13))
        Text(reel.caption.isEmpty ? "من غير كابشن" : reel.caption).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(3)
        ForEach(Platform.allCases.filter { platforms.contains($0) && reel.caption(for: $0) != reel.caption }, id: \.self) { platform in
          Text("\(platform.title): \(reel.caption(for: platform))").font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(3)
        }
        if platforms.contains(.instagram), let comment = reel.firstComment { Text("أول كومنت: \(comment)").font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(2) }
        if reel.replyKeyword != nil || reel.answersAll, let link = reel.replyLink {
          Text("\(ReplyRule(title: "", keyword: reel.replyKeyword ?? "", answersAll: reel.answersAll, link: link, mediaIDs: []).name) يوصّل: \(link.host() ?? "")").font(.plex(13)).foregroundStyle(.token(.muted))
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, 12)
  }
}
