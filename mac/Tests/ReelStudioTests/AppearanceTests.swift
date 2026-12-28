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
    UserDefaults.discard(name)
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

/// The scroll bar is drawn over the page, at the left or the right depending on the Mac's language.
@MainActor @Test func theScrollBarHasItsOwnSpace() async throws {
  var content = CGRect.zero
  let page = PageScroll {
    Color.red.frame(height: 2000)
      .background { GeometryReader { area in Color.clear.onAppear { content = area.frame(in: .global) } } }
  }
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  defer { window.close() }
  let view = NSHostingView(rootView: page.padding(.horizontal, 20))
  window.contentView = view
  window.orderBack(nil)
  func scroll(in view: NSView) -> NSScrollView? {
    (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scroll(in: $0) }.first
  }
  for _ in 0..<40 where scroll(in: view) == nil || content == .zero {
    view.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
  }
  let area = try #require(scroll(in: view))
  let bounds = area.convert(area.bounds, to: nil)
  #expect(content.minX == 20 && content.maxX == 480)  // the page itself has not moved
  let bar = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)
  #expect(content.minX - bounds.minX >= bar && bounds.maxX - content.maxX >= bar)
}

/// On a crowded page the box was squeezed and the text was not, so what was typed showed above it.
@MainActor @Test(arguments: [1, 3, 5]) func aFieldIsNeverSmallerThanItsText(lines: Int) {
  let field = NSHostingController(rootView: LabeledField(title: "الكابشن", text: .constant("كلام"), lines: lines, hidesTitle: true))
  let free = field.sizeThatFits(in: CGSize(width: 400, height: 1000)).height
  #expect(field.sizeThatFits(in: CGSize(width: 400, height: 50)).height == free)
  #expect(lines == 1 || free >= CGFloat(lines) * 24 + 22)
}
