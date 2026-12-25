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
      VStack(spacing: 4) {
        IconView(screen.icon)
        Text(screen.title).font(.plex(13, selected ? .semibold : .regular))
      }
      .foregroundStyle(.token(selected ? .fg : .muted))
      .frame(maxWidth: .infinity)
      .padding(.vertical, 10)
      .contentShape(.rect(cornerRadius: 20))
      .background { if selected { Color.clear.card(radius: 20).matchedGeometryEffect(id: "selected", in: selection) } }
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

extension Locale {
  /// Arabic text with Western digits.
  static let western = Locale(identifier: "ar_EG@numbers=latn")
}
