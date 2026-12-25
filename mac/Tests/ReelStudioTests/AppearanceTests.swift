import AppKit
import SwiftUI
import Testing

@testable import ReelStudio

/// The real root view, switched the way the settings page switches it.
/// SwiftUI's preferredColorScheme(nil) kept the old look in the app's window, so the app's own appearance is set.
@MainActor @Test func likeTheMacUndoesAForcedAppearance() async throws {
  let name = "reelstudio-\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: name))
  let app = NSApplication.shared
  defer {
    defaults.removePersistentDomain(forName: name)
    app.appearance = nil
  }
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680), styleMask: [], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  defer { window.close() }
  defaults.set(Appearance.dark.rawValue, forKey: "appearance")
  let model = AppModel { throw CancellationError() }
  window.contentView = NSHostingView(rootView: RootView(model: model).defaultAppStorage(defaults))
  window.orderBack(nil)
  func waitUntil(_ done: () -> Bool) async throws {
    for _ in 0..<40 where !done() { try await Task.sleep(for: .milliseconds(50)) }
  }
  try await waitUntil { app.appearance?.name == .darkAqua }
  #expect(app.appearance?.name == .darkAqua)
  defaults.set(Appearance.light.rawValue, forKey: "appearance")
  try await waitUntil { app.appearance?.name == .aqua }
  #expect(app.appearance?.name == .aqua)
  defaults.set(Appearance.system.rawValue, forKey: "appearance")
  try await waitUntil { app.appearance == nil }
  #expect(app.appearance == nil && window.appearance == nil)
}
