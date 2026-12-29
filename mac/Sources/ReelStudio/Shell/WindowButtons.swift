import AppKit
import SwiftUI

/// Room for the window's own buttons. They sit over the rail or over the page, depending on the Mac's language.
enum WindowButtons {
  static func insets(titlebar: NSUserInterfaceLayoutDirection) -> (rail: CGFloat, content: CGFloat) {
    titlebar == .leftToRight ? (12, 36) : (36, 12)
  }

  /// Whether nothing of ours is there, so it is the window's own edge. `point` is from the top left, and the rail is
  /// on the right.
  static func isEdge(_ point: CGPoint, width: CGFloat, titlebar: NSUserInterfaceLayoutDirection) -> Bool {
    let insets = insets(titlebar: titlebar)
    return point.y >= 0 && point.y < (point.x > width - 118 ? insets.rail : insets.content)
  }

  enum Action { case fill, minimize, nothing }
  /// What the user chose in the Mac's settings, under Desktop & Dock.
  static func action(_ setting: String?) -> Action {
    switch setting {
    case "Minimize": .minimize
    case "None": .nothing
    default: .fill
    }
  }
}

struct TitlebarReader: NSViewRepresentable {
  let found: (NSUserInterfaceLayoutDirection) -> Void

  func makeNSView(context: Context) -> Reader { Reader(found: found) }
  func updateNSView(_ view: Reader, context: Context) {}

  final class Reader: NSView {
    private let found: (NSUserInterfaceLayoutDirection) -> Void
    private var monitor: Any?

    init(found: @escaping (NSUserInterfaceLayoutDirection) -> Void) {
      self.found = found
      super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
      guard let direction = window?.windowTitlebarLayoutDirection else { return }
      // The page covers the title bar, so the Mac does not see two clicks on it.
      monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
        MainActor.assumeIsolated { self?.takes(event) ?? false } ? nil : event
      }
      // Not during the current view update.
      Task { @MainActor [found] in found(direction) }
    }

    /// Returns whether the click was the window's.
    func takes(_ event: NSEvent) -> Bool {
      guard event.clickCount == 2, let window, event.window === window, !window.styleMask.contains(.fullScreen), let content = window.contentView else { return false }
      let place = content.convert(event.locationInWindow, from: nil)
      let point = CGPoint(x: place.x, y: content.isFlipped ? place.y : content.bounds.height - place.y)
      guard WindowButtons.isEdge(point, width: content.bounds.width, titlebar: window.windowTitlebarLayoutDirection) else { return false }
      let isOnButton = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains { type in
        window.standardWindowButton(type).map { $0.convert($0.bounds, to: nil).contains(event.locationInWindow) } ?? false
      }
      if isOnButton { return false }
      switch WindowButtons.action(UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
      case .fill: window.zoom(nil)
      case .minimize: window.miniaturize(nil)
      case .nothing: break
      }
      return true
    }
  }
}
