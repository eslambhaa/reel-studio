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
        .overlay(alignment: .bottomLeading) { NewsNote(model: model).padding(.bottom, 84) }  // above the bar of a step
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
      scrolling { SettingsView(model: model, theme: $theme, appearance: $appearance) }
    } else if !model.licensing.state.isOpen {
      LicenceView(model: model)
    } else if let problem = model.problem {
      ErrorView(problem: problem)
    } else if let library = model.library, model.isLoaded {
      switch model.screen {
      case .newReel: NewReelView(model: model, new: model.newReel, media: library.media)
      case .carousel: CarouselView(model: model, form: model.carousel)
      case .batch: BatchView(model: model, form: model.batch, media: library.media)
      case .reel(let id):
        if let entry = model.entries.first(where: { $0.id == id }) {
          ReelView(model: model, entry: entry, library: library).id(id)
        }
      case .reels: scrolling { ReelsView(model: model) }
      case .setup: scrolling { SetupView(model: model, library: library) }
      case .accounts: scrolling { AccountsView(model: model, store: library.store) }
      case .stats: scrolling { StatsView(model: model) }
      case .replies: scrolling { RepliesView(model: model, store: library.store) }
      default: scrolling { HomeView(model: model) }
      }
    } else {
      ProgressView().accessibilityLabel("بنفتح بياناتك")
    }
  }

  private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
    PageScroll {
      if model.isStale && model.screen != .settings {
        WarningRow(text: "مش قادرين نحدّث البيانات دلوقتي. هنحاول تاني لوحدنا كل دقيقة.")
      }
      if model.unreadable > 0 && model.screen != .settings { unreadable }
      content()
    }
    .id(model.screen)  // each page opens at its top
  }

  private var unreadable: some View {
    WarningRow(
      text: "فيه \(model.unreadable) حاجة مش قادرين نقراها. محفوظة زي ما هي، وممكن تحتاج نسخة أحدث من التطبيق.")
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
