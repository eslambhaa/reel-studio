import AppKit
import ReelStudioCore
import SwiftUI

@main
struct ReelStudioApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  init() { Theme.registerFonts() }

  var body: some Scene {
    let model = delegate.model
    Window(AppInfo.name, id: "main") {
      RootView(model: model)
        .frame(minWidth: 1000, maxWidth: .infinity, minHeight: 680, maxHeight: .infinity)
        .task {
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
      CommandGroup(replacing: .newItem) {
        Button("ريل جديد") { Task { await model.show(.newReel) } }.keyboardShortcut("n")
      }
      CommandGroup(after: .sidebar) {
        Button(Screen.home.title) { Task { await model.show(.home) } }.keyboardShortcut("1")
        Button(Screen.reels.title) { Task { await model.show(.reels) } }.keyboardShortcut("2")
      }
      CommandGroup(replacing: .appSettings) {
        Button("\(Screen.settings.title)…") { Task { await model.show(.settings) } }.keyboardShortcut(",")
      }
    }
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let model = AppModel {
    let library = try Library(directory: AppModel.dataDirectory())
    #if DEBUG
      if ProcessInfo.processInfo.environment["REELSTUDIO_DEMO"] == "1" { try await Demo.fill(library) }
    #endif
    return library
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if model.leave == nil && model.newReel.video == nil { return .terminateNow }
    Task { sender.reply(toApplicationShouldTerminate: await model.canQuit(ask: Self.ask)) }
    return .terminateLater
  }

  private static func ask(_ question: QuitQuestion) async -> QuitAnswer {
    let alert = NSAlert()
    alert.addButton(withTitle: question == .unsavedReel ? "احفظ مسودة" : "حاول تاني")
    alert.addButton(withTitle: "إلغاء")
    alert.addButton(withTitle: "اقفل من غير حفظ").hasDestructiveAction = true
    alert.messageText = question == .unsavedReel ? "الريل الجديد لسه ما اتحفظش" : "آخر تعديل ما اتحفظش"
    alert.informativeText = "لو قفلت من غير حفظ، مش هتقدر ترجّع اللي كتبته."
    switch alert.runModal() {
    case .alertFirstButtonReturn: return .save
    case .alertThirdButtonReturn: return .discard
    default: return .cancel
    }
  }
}
