import AppKit
import ReelStudioCore
import SwiftUI
import Testing

@testable import ReelStudio

/// The fields hide the system's own mark, so they must say when they have the keyboard.
@MainActor @Test(arguments: [1, 5]) func fieldsKnowWhenTheyHaveTheKeyboard(lines: Int) async throws {
  var changes: [Bool] = []
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  defer { window.close() }
  let root = NSHostingView(
    rootView: Group {
      if lines == 1 {
        ArabicTextField(title: "خانة", text: .constant(""), onFocus: { changes.append($0) })
      } else {
        ArabicTextEditor(title: "خانة", text: .constant(""), onFocus: { changes.append($0) })
      }
    })
  window.contentView = root
  func field(in view: NSView) -> NSView? {
    view is NSTextField || view is NSTextView ? view : view.subviews.lazy.compactMap { field(in: $0) }.first
  }
  root.layoutSubtreeIfNeeded()
  let view = try #require(field(in: root))
  #expect(window.makeFirstResponder(view))
  #expect(changes == [true])
  #expect(window.makeFirstResponder(nil))
  #expect(changes == [true, false])
}

@MainActor @Observable private final class Typed { var text = "" }
private struct OneField: View {
  @Bindable var typed: Typed
  var isLatin = false
  var body: some View { ArabicTextField(title: "خانة", text: $typed.text, isLatin: isLatin) }
}

/// The first letter changed the way a link is written, and that took the keyboard away.
@MainActor @Test(arguments: [false, true]) func typingKeepsTheKeyboard(isLatin: Bool) async throws {
  let typed = Typed()
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  defer { window.close() }
  let root = NSHostingView(rootView: OneField(typed: typed, isLatin: isLatin))
  window.contentView = root
  func field(in view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap { field(in: $0) }.first }
  root.layoutSubtreeIfNeeded()
  #expect(window.makeFirstResponder(try #require(field(in: root))))
  for letter in ["a", "b", "c"] {
    (window.firstResponder as? NSTextView)?.insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0))
    try await Task.sleep(for: .milliseconds(50))
    root.layoutSubtreeIfNeeded()
  }
  #expect(typed.text == "abc")
  // And empty again, as when it is typed anew.
  for _ in 0..<3 {
    (window.firstResponder as? NSTextView)?.deleteBackward(nil)
    try await Task.sleep(for: .milliseconds(50))
    root.layoutSubtreeIfNeeded()
  }
  #expect(typed.text.isEmpty && window.firstResponder is NSTextView)
}

/// Every field of the real pages, three letters each.
@MainActor @Test(arguments: ["new", "reel", "carousel", "ideas", "replies", "instagram", "facebook", "youtube", "setup"])
func everyFieldKeepsTheKeyboard(page: String) async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
  defer { try? FileManager.default.removeItem(at: directory) }
  let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
  let http = FakeHTTP { _, _ in .offline }.http
  let replies = Replies(secrets: secrets, http: http, script: { Data() }, pause: {})
  let model = AppModel(replies: replies, publisher: Publisher(replies: replies, secrets: secrets, http: http)) {
    try Library(directory: directory)
  }
  await model.load()
  let store = try #require(model.library?.store)
  switch page {
  case "new": await model.show(.newReel)
  case "reel":
    let id = UUID()
    _ = try await store.save(
      ReelDraft(reel: Reel(id: id, title: "ريل", videoPath: "media/\(id)/video.mp4"), platforms: [.instagram], scheduledAt: nil), at: .now)
    await model.load()
    await model.show(.reel(id))
  case "carousel": await model.show(.carousel)
  case "ideas":
    model.reelsWay = .ideas
    await model.show(.reels)
  case "replies": await model.show(.replies)
  case "setup":
    await model.noteSetup()
    await model.confirmAccount()
    await model.show(.setup)
  default: await model.show(.accounts)
  }
  // The second step is the first with something to type.
  let ways = ["instagram false ", "facebook false "]
  for way in ways { model.metaLogin.progress[way] = 1 }
  defer { for way in ways { model.metaLogin.progress[way] = nil } }
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1280, height: 2400), styleMask: [], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  defer { window.close() }
  let form: AnyView? =
    switch page {
    case "youtube": AnyView(YouTubeForm(model: model, store: store))
    case "instagram": AnyView(ConnectSteps(model: model, store: store, place: .instagram))
    case "facebook": AnyView(ConnectSteps(model: model, store: store, place: .facebook))
    default: nil
    }
  let root = NSHostingView(rootView: form ?? AnyView(RootView(model: model)))
  window.contentView = root
  func fields() -> [NSView] {
    func all(_ view: NSView) -> [NSView] {
      ((view as? NSTextField)?.isEditable ?? (view as? NSTextView)?.isEditable ?? false ? [view] : []) + view.subviews.flatMap(all)
    }
    return all(root)
  }
  func settle() async throws {
    root.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(60))
  }
  for _ in 0..<5 { try await settle() }
  let count = fields().count
  #expect(count > 0, "the page has fields")
  for index in 0..<count where index < fields().count {
    let field = fields()[index]
    let name = "\(page) \(index) \(field.accessibilityLabel() ?? "")"
    #expect(window.makeFirstResponder(field), "\(name)")
    let writer = window.firstResponder
    #expect(writer is NSTextView, "\(name)")
    for letter in ["a", "b", "c"] {
      (window.firstResponder as? NSTextView)?.insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0))
      try await settle()
    }
    #expect(window.firstResponder === writer, "\(name) lost the keyboard")
  }
}
