import AppKit
import ReelStudioCore
import SwiftUI

struct TopBar: View {
  @Binding var appearance: Appearance
  @Environment(\.colorScheme) private var scheme
  @State private var titlebar = NSUserInterfaceLayoutDirection.leftToRight

  /// The window's own buttons follow the Mac's language, not the app's.
  static func endInset(titlebar: NSUserInterfaceLayoutDirection) -> CGFloat { titlebar == .leftToRight ? 84 : 12 }

  var body: some View {
    HStack {
      Spacer()
      Menu {
        Picker("المظهر", selection: $appearance) {
          ForEach(Appearance.allCases, id: \.self) { Text($0.title) }
        }
        .pickerStyle(.inline)
      } label: {
        Image(systemName: scheme == .dark ? "moon" : "sun.max")
          .frame(width: 36, height: 36)
          .contentShape(.rect)
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .foregroundStyle(.token(.muted))
      .frame(width: 36, height: 36)
      .card(.card, radius: 10)
      .help("المظهر")
      .accessibilityLabel("المظهر")
    }
    .padding(.leading, 12)
    .padding(.trailing, Self.endInset(titlebar: titlebar))
    .frame(height: 56)
    .background(TitlebarReader { titlebar = $0 })
  }
}

private struct TitlebarReader: NSViewRepresentable {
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
