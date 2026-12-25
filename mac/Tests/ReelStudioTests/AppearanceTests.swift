import AppKit
import Foundation
import ReelStudioCore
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

@MainActor @Test func everyPageOpensAtItsTop() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
  defer { try? FileManager.default.removeItem(at: directory) }
  let library = try Library(directory: directory)
  let store = library.store
  for number in 1...40 {
    let reel = Reel(title: "ريل \(number)", videoPath: "/v.mp4")
    let due = Date.now.addingTimeInterval(Double(number) * 3600)
    let entry = try await store.save(ReelDraft(reel: reel, platforms: [.instagram], scheduledAt: due), at: .now)
    try await store.apply(.submit, to: entry.posts[0].id, at: .now)
  }
  let model = AppModel { library }
  await model.load()
  await model.show(.reels)
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680), styleMask: [], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  defer { window.close() }
  let root = NSHostingView(rootView: RootView(model: model))
  window.contentView = root
  window.orderBack(nil)
  func scroll(in view: NSView) -> NSScrollView? {
    (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scroll(in: $0) }.first
  }
  try await Task.sleep(for: .milliseconds(300))
  let reels = try #require(scroll(in: root))
  let top = reels.contentView.bounds.origin.y
  reels.contentView.scroll(to: NSPoint(x: 0, y: 600))
  #expect(reels.contentView.bounds.origin.y == 600)
  await model.show(.home)
  try await Task.sleep(for: .milliseconds(800))  // the old page fades out first
  #expect(try #require(scroll(in: root)).contentView.bounds.origin.y == top)
}
