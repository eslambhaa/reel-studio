import ReelStudioCore
import SwiftUI

@main
struct ReelStudioApp: App {
  @State private var model = AppModel { try Self.openStore() }

  init() { Theme.registerFonts() }

  var body: some Scene {
    Window(AppInfo.name, id: "main") {
      RootView(model: model)
        .frame(minWidth: 1000, maxWidth: .infinity, minHeight: 680, maxHeight: .infinity)
        .task {
          await model.load()
          #if DEBUG
            if ProcessInfo.processInfo.environment["REELSTUDIO_DEMO"] == "1", model.reels.isEmpty,
              let store = try? Self.openStore()
            {
              try? await Demo.fill(store)
            }
          #endif
          // Every minute, and right after the Mac wakes: this clock keeps counting during sleep.
          while !Task.isCancelled {
            await model.load()
            try? await Task.sleep(for: .seconds(60), clock: .continuous)
          }
        }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1280, height: 860)
    .commands {
      CommandGroup(after: .sidebar) {
        Button(Screen.home.title) { model.screen = .home }.keyboardShortcut("1")
        Button(Screen.reels.title) { model.screen = .reels }.keyboardShortcut("2")
      }
      CommandGroup(replacing: .appSettings) {
        Button("\(Screen.settings.title)…") { model.screen = .settings }.keyboardShortcut(",")
      }
    }
  }

  private static func openStore() throws -> ReelStore { try ReelStore(directory: AppModel.dataDirectory()) }
}
