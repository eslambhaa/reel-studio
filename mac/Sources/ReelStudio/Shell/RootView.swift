import ReelStudioCore
import SwiftUI

struct RootView: View {
  let model: AppModel
  @AppStorage("theme") private var theme = AppTheme.paper
  @AppStorage("appearance") private var appearance = Appearance.system

  var body: some View {
    HStack(spacing: 0) {
      Sidebar(model: model)
      VStack(spacing: 0) {
        TopBar(appearance: $appearance)
        content
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .card(.card, radius: 20)
          .padding([.bottom, .trailing], 12)
      }
    }
    .background(.token(.ground))
    .ignoresSafeArea()
    .environment(\.layoutDirection, .rightToLeft)
    .environment(\.appTheme, theme)
    .environment(\.locale, .western)
    .preferredColorScheme(appearance.scheme)
  }

  @ViewBuilder private var content: some View {
    if let problem = model.problem {
      ErrorView(problem: problem)
    } else if !model.isLoaded {
      ProgressView().accessibilityLabel("بنفتح بياناتك")
    } else {
      VStack(spacing: 0) {
        if model.unreadable > 0 {
          Label(
            "فيه \(model.unreadable) حاجة مش قادرين نقراها. محفوظة زي ما هي، وممكن تحتاج نسخة أحدث من التطبيق.",
            systemImage: "exclamationmark.triangle"
          )
          .font(.plex(13, .medium)).foregroundStyle(.token(.warnInk))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 14).padding(.vertical, 8)
          .background(.token(.warn), in: .rect(cornerRadius: 12))
          .padding(EdgeInsets(top: 20, leading: 32, bottom: 0, trailing: 32))
        }
        HomeView(reels: model.reels, posts: model.posts, now: model.now)
      }
    }
  }
}

enum Appearance: String, CaseIterable {
  case system, light, dark

  var title: String {
    switch self {
    case .system: "زي الماك"
    case .light: "فاتح"
    case .dark: "داكن"
    }
  }

  var scheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}
