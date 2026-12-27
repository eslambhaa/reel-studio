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
        .modifier(WindowOpener { delegate.openWindow = $0 })
        .frame(minWidth: 1000, maxWidth: .infinity, minHeight: 680, maxHeight: .infinity)
        .task {
          // Every minute, and right after the Mac wakes: this clock keeps counting during sleep.
          while !Task.isCancelled {
            await model.load()
            try? await Task.sleep(for: .seconds(60), clock: .continuous)
          }
        }
        .task(id: model.library == nil) {
          while !Task.isCancelled, let library = model.library {
            await model.publisher.step(in: library)
            await model.load()
            try? await Task.sleep(for: .seconds(60), clock: .continuous)
          }
        }
        .task(id: model.library == nil) {
          while !Task.isCancelled, model.library != nil {
            await model.pullNumbers()
            try? await Task.sleep(for: .seconds(1800), clock: .continuous)
          }
        }
        .task(id: model.library == nil) {
          // Apart from the lists: a slow line must not hold them.
          while !Task.isCancelled, let store = model.library?.store {
            await model.replies.refresh(in: store)
            try? await Task.sleep(for: .seconds(60), clock: .continuous)
          }
        }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1280, height: 860)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("ريل جديد") { delegate.go(to: .newReel) }.keyboardShortcut("n")
      }
      CommandGroup(after: .sidebar) {
        Button(Screen.home.title) { delegate.go(to: .home) }.keyboardShortcut("1")
        Button(Screen.reels.title) { delegate.go(to: .reels) }.keyboardShortcut("2")
        Button(Screen.replies.title) { delegate.go(to: .replies) }.keyboardShortcut("3")
        Button(Screen.stats.title) { delegate.go(to: .stats) }.keyboardShortcut("4")
      }
      CommandGroup(replacing: .appSettings) {
        Button("\(Screen.settings.title)…") { delegate.go(to: .settings) }.keyboardShortcut(",")
      }
    }
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let model = AppModel {
    // One copy of the app at a time: two would overwrite each other's edits.
    let library = try Library(directory: AppModel.dataDirectory(), exclusive: true)
    #if DEBUG
      if ProcessInfo.processInfo.environment["REELSTUDIO_DEMO"] == "1" { try await Demo.fill(library) }
    #endif
    return library
  }

  /// Closing the window is not quitting: nothing typed is lost, and scheduled reels need the app open.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  /// From the page: SwiftUI does not bring back a closed window by itself.
  var openWindow: (() -> Void)?

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if !hasVisibleWindows { openWindow?() }
    return true
  }

  /// From the menus, which also work while the window is closed.
  func go(to screen: Screen) {
    openWindow?()
    Task { await model.show(screen) }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if model.leave == nil && model.newReel.isUntouched { return .terminateNow }
    Task { sender.reply(toApplicationShouldTerminate: await model.canQuit(ask: Self.ask)) }
    return .terminateLater
  }

  private static func ask(_ question: QuitQuestion) async -> QuitAnswer {
    let alert = NSAlert()
    var answers: [QuitAnswer] = [.cancel, .discard]
    switch question {
    case .unsavedReel:
      alert.messageText = "الريل الجديد لسه ما اتحفظش"
      alert.addButton(withTitle: "احفظ مسودة")
      answers.insert(.save, at: 0)
    case .saveFailed:
      alert.messageText = "آخر تعديل ما اتحفظش"
      alert.addButton(withTitle: "حاول تاني")
      answers.insert(.save, at: 0)
    case .unfinishedReel:
      alert.messageText = "بدأت ريل جديد من غير فيديو، فمش هيتحفظ"
    }
    alert.addButton(withTitle: "إلغاء")
    alert.addButton(withTitle: "اقفل من غير حفظ").hasDestructiveAction = true
    alert.informativeText = "لو قفلت من غير حفظ، مش هتقدر ترجّع اللي كتبته."
    let pressed = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    return answers.indices.contains(pressed) ? answers[pressed] : .cancel
  }
}

private struct WindowOpener: ViewModifier {
  let found: (@escaping () -> Void) -> Void
  @Environment(\.openWindow) private var openWindow

  init(_ found: @escaping (@escaping () -> Void) -> Void) { self.found = found }

  func body(content: Content) -> some View { content.onAppear { found { openWindow(id: "main") } } }
}
