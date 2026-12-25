import AppKit
import SwiftUI

/// Room for the window's own buttons. They sit over the rail or over the page, depending on the Mac's language.
enum WindowButtons {
  static func insets(titlebar: NSUserInterfaceLayoutDirection) -> (rail: CGFloat, content: CGFloat) {
    titlebar == .leftToRight ? (12, 36) : (36, 12)
  }
}

struct TitlebarReader: NSViewRepresentable {
  let found: (NSUserInterfaceLayoutDirection) -> Void

  func makeNSView(context: Context) -> Reader { Reader(found: found) }
  func updateNSView(_ view: Reader, context: Context) {}

  final class Reader: NSView {
    private let found: (NSUserInterfaceLayoutDirection) -> Void

    init(found: @escaping (NSUserInterfaceLayoutDirection) -> Void) {
      self.found = found
      super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let direction = window?.windowTitlebarLayoutDirection else { return }
      // Not during the current view update.
      Task { @MainActor [found] in found(direction) }
    }
  }
}
