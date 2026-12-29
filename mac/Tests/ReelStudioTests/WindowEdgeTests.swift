import AppKit
import Testing

@testable import ReelStudio

@MainActor @Suite struct WindowEdgeTests {
  /// The rail or the page begins higher, on the side without the window's buttons.
  @Test func theEdgeIsWhereNothingOfOursIs() {
    func isEdge(_ x: CGFloat, _ y: CGFloat, _ titlebar: NSUserInterfaceLayoutDirection) -> Bool {
      WindowButtons.isEdge(CGPoint(x: x, y: y), width: 1280, titlebar: titlebar)
    }
    #expect(isEdge(600, 30, .leftToRight) && !isEdge(600, 40, .leftToRight))
    #expect(isEdge(1240, 5, .leftToRight) && !isEdge(1240, 20, .leftToRight), "the rail")
    #expect(isEdge(600, 5, .rightToLeft) && !isEdge(600, 20, .rightToLeft), "the page's buttons")
    #expect(isEdge(1240, 30, .rightToLeft) && !isEdge(600, -1, .rightToLeft))
  }

  @Test func theMacsOwnChoiceIsKept() {
    #expect([nil, "Maximize", "Fill", "Minimize", "None"].map(WindowButtons.action) == [.fill, .fill, .fill, .minimize, .nothing])
  }

  private final class Window: NSWindow {
    var zooms = 0
    override func zoom(_ sender: Any?) { zooms += 1 }
    override func miniaturize(_ sender: Any?) { zooms += 1 }
  }

  @Test func twoClicksOnTheEdgeAreTheWindows() throws {
    let window = Window(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    let view = TitlebarReader.Reader { _ in }
    window.contentView?.addSubview(view)
    let height = try #require(window.contentView?.bounds.height)
    func click(_ count: Int, _ y: CGFloat) throws -> Bool {
      view.takes(try #require(NSEvent.mouseEvent(
        with: .leftMouseDown, location: NSPoint(x: 500, y: height - y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
        eventNumber: 0, clickCount: count, pressure: 1)))
    }
    #expect(try !click(1, 5) && !click(2, 200) && window.zooms == 0)
    #expect(try click(2, 5))
    let isSetToNothing = WindowButtons.action(UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) == .nothing
    #expect(window.zooms == (isSetToNothing ? 0 : 1))
  }
}
