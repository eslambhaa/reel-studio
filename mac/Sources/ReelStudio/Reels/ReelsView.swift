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
  @State private var isApproving = false
  @State private var notApproved: [String] = []
  @State private var filter = ReelFilter.all
  @Namespace private var selection

  var body: some View {
    HStack {
      PageHeader(Screen.reels.title)
      Spacer()
      Button("كاروسيل صور") { Task { await model.show(.carousel) } }.buttonStyle(QuietButton())
      Button("كذا ريل مرة واحدة") { Task { await model.show(.batch) } }.buttonStyle(QuietButton())
      NewReelButton(model: model)
    }
    Choices(options: Way.allCases, choice: $model.reelsWay, title: \.title)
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
        Button("وافق عليهم مرة واحدة") { isApproving = true }.buttonStyle(PrimaryButton())
      }
      .foregroundStyle(.token(.fg)).padding(.horizontal, 20).padding(.vertical, 14).card()
      .confirmationDialog("توافق على \(ready.count) ريلز؟", isPresented: $isApproving) {
        Button("وافق وجدولهم") { Task { notApproved = await model.approveAll(ready) } }
        Button("إلغاء", role: .cancel) {}
      } message: {
        Text(ready.map { "«\($0.reel.title)» على \($0.draft.platforms.names)، \(ArabicDate.text($0.draft.scheduledAt!, now: model.now))" }.joined(separator: "\n"))
      }
    }
    ForEach(notApproved, id: \.self) { WarningRow(text: $0) }
  }

  @ViewBuilder private var list: some View {
    waiting
    if model.entries.isEmpty {
      Text("ريلزك هتظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.horizontal, 4)
    } else {
      filters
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

  private var filters: some View {
    HStack(spacing: 0) {
      ForEach(ReelFilter.allCases, id: \.self) { choice in
        let selected = choice == filter
        Button {
          filter = choice
        } label: {
          ChoiceLabel(selected: selected) { Text(choice.title).font(.plex(15, $0)) }
            .padding(.horizontal, 18).frame(minHeight: 44)
            .matchedGeometryEffect(id: choice, in: selection)
            .contentShape(.capsule)
        }
        .buttonStyle(.bare(999))
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .background {
      Capsule().fill(.token(.card)).matchedGeometryEffect(id: filter, in: selection, isSource: false)
    }
    .selectionMotion(filter)
    .padding(4)
    .background(.token(.fill), in: .capsule)
  }
}
