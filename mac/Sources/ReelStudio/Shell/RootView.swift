import ReelStudioCore
import SwiftUI

struct RootView: View {
  let model: AppModel
  @AppStorage("appearance") private var appearance = Appearance.system

  var body: some View {
    HStack(spacing: 0) {
      Sidebar(model: model)
      VStack(spacing: 0) {
        TopBar(appearance: $appearance)
        content
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .card(.sheet, radius: 20)
          .padding([.bottom, .trailing], 12)
      }
    }
    .background(Color(.surface))
    .ignoresSafeArea()
    .environment(\.layoutDirection, .rightToLeft)
    .environment(\.locale, .western)
    .preferredColorScheme(appearance.scheme)
  }

  @ViewBuilder private var content: some View {
    if let problem = model.problem {
      ErrorView(problem: problem)
    } else if !model.isLoaded {
      ProgressView().accessibilityLabel("بنفتح بياناتك")
    } else {
      HomeView(reels: model.reels, posts: model.posts)
    }
  }
}

enum Appearance: String {
  case system, light, dark

  var scheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}
