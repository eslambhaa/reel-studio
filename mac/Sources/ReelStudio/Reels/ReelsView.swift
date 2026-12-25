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
  let model: AppModel
  @State private var filter = ReelFilter.all
  @Namespace private var selection

  var body: some View {
    HStack {
      PageHeader(Screen.reels.title)
      Spacer()
      NewReelButton(model: model)
    }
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
              entry.status.badge
            }
            .contentShape(.rect)
          }
          .buttonStyle(.bare(20))
          .help(entry.reel.title)
          .accessibilityLabel("\(entry.reel.title)، \(entry.status.badge.text)")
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
        .buttonStyle(.bare(.infinity))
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
