import ReelStudioCore
import SwiftUI

extension Screen {
  var title: String {
    if self == .setup { return "اربط حساباتك" }
    return switch tab {
    case .settings: "الإعدادات"
    case .replies: "الردود"
    case .stats: "التحليلات"
    case .accounts: "الحسابات"
    case .reels: "الريلز"
    default: "الرئيسية"
    }
  }

  var icon: Icon {
    switch tab {
    case .settings: .settings
    case .replies: .reply
    case .stats: .stats
    case .accounts: .link
    case .reels: .play
    default: .home
    }
  }
}

struct Rail: View {
  let model: AppModel
  @Namespace private var selection

  var body: some View {
    VStack(spacing: 6) {
      item(.home)
      item(.reels)
      item(.replies)
      item(.stats)
      item(.accounts)
      Spacer()
      RefreshButton(model: model)
      item(.settings)
    }
    // One card that moves. A card per button would fade out and in on the way.
    .background {
      Color.clear.card(radius: 20).matchedGeometryEffect(id: model.screen.tab, in: selection, isSource: false)
    }
    .selectionMotion(model.screen.tab)
    .padding(.horizontal, 8).padding(.vertical, 10)
    .frame(width: 92)
    .card(.rail, radius: 28)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("التنقل")
  }

  private func item(_ screen: Screen) -> some View {
    let selected = model.screen.tab == screen
    return Button {
      Task { await model.show(screen) }
    } label: {
      ChoiceLabel(selected: selected) { weight in
        VStack(spacing: 4) {
          IconView(screen.icon)
          Text(screen.title).font(.plex(13, weight))
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 10)
      .contentShape(.rect(cornerRadius: 20))
      .matchedGeometryEffect(id: screen, in: selection)
    }
    .buttonStyle(.bare(20))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

extension Locale {
  /// Arabic text with Western digits.
  static let western = Locale(identifier: "ar_EG@numbers=latn")
}
