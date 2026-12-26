import AppKit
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
