import AppKit
import ReelStudioCore
import SwiftUI

struct RootView: View {
  let model: AppModel
  @AppStorage("theme") private var theme = AppTheme.paper
  @AppStorage("appearance") private var appearance = Appearance.system
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var titlebar = NSUserInterfaceLayoutDirection.leftToRight

  var body: some View {
    let insets = WindowButtons.insets(titlebar: titlebar)
    HStack(alignment: .top, spacing: 20) {
      Rail(model: model).padding(.top, insets.rail)
      ZStack { page.transition(Motion.page(reduced: reduced)) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .selectionMotion(model.screen)
        .padding(.top, insets.content)
    }
    .padding(EdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16))
    .background(TitlebarReader { titlebar = $0 })
    .background(.token(.ground))
    .ignoresSafeArea()
    .environment(\.layoutDirection, .rightToLeft)
    .environment(\.appTheme, theme)
    .selectionMotion(theme)
    .environment(\.locale, .western)
    // Not preferredColorScheme: going back to nil leaves the window in the look it was forced to.
    .onChange(of: appearance, initial: true) { NSApplication.shared.appearance = appearance.native }
  }

  @ViewBuilder private var page: some View {
    // Settings do not need the data, so they open even when it cannot be read.
    if model.screen == .settings {
      ScrollView { SettingsView(theme: $theme, appearance: $appearance) }
    } else if let problem = model.problem {
      ErrorView(problem: problem)
    } else if !model.isLoaded {
      ProgressView().accessibilityLabel("بنفتح بياناتك")
    } else {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if model.unreadable > 0 { unreadable }
          if model.screen == .reels {
            ReelsView(reels: model.reels, posts: model.posts)
          } else {
            HomeView(reels: model.reels, posts: model.posts, now: model.now)
          }
        }
      }
      .id(model.screen)  // each page opens at its top
    }
  }

  private var unreadable: some View {
    HStack(spacing: 8) {
      IconView(.alert, size: 18)
      Text("فيه \(model.unreadable) حاجة مش قادرين نقراها. محفوظة زي ما هي، وممكن تحتاج نسخة أحدث من التطبيق.")
    }
    .font(.plex(13)).foregroundStyle(.token(.warnInk))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16).padding(.vertical, 8)
    .background(.token(.warn), in: .rect(cornerRadius: 14))
    .accessibilityElement(children: .combine)
  }
}

enum Appearance: String, CaseIterable {
  case light, dark, system

  var title: String {
    switch self {
    case .light: "فاتح"
    case .dark: "داكن"
    case .system: "زي الماك"
    }
  }

  /// nil follows the Mac.
  var native: NSAppearance? {
    switch self {
    case .system: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }
}
