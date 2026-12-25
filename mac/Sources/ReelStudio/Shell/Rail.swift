import ReelStudioCore
import SwiftUI

extension Screen {
  var title: String {
    switch self {
    case .home: "الرئيسية"
    case .reels: "الريلز"
    case .settings: "الإعدادات"
    }
  }

  var icon: Icon {
    switch self {
    case .home: .home
    case .reels: .play
    case .settings: .settings
    }
  }
}

struct Rail: View {
  @Bindable var model: AppModel
  @Namespace private var selection

  var body: some View {
    VStack(spacing: 6) {
      item(.home)
      item(.reels)
      Spacer()
      item(.settings)
    }
    // One card that moves. A card per button would fade out and in on the way.
    .background { Color.clear.card(radius: 20).matchedGeometryEffect(id: model.screen, in: selection, isSource: false) }
    .selectionMotion(model.screen)
    .padding(.horizontal, 8).padding(.vertical, 10)
    .frame(width: 92)
    .card(.rail, radius: 28)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("التنقل")
  }

  private func item(_ screen: Screen) -> some View {
    let selected = model.screen == screen
    return Button {
      model.screen = screen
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
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

extension Locale {
  /// Arabic text with Western digits.
  static let western = Locale(identifier: "ar_EG@numbers=latn")
}
