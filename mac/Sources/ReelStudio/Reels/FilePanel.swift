import AppKit
import UniformTypeIdentifiers

/// Files in the order they were picked in. The panel itself lists them in the order of its folder.
struct PickOrder {
  private(set) var files: [URL] = []

  mutating func update(_ picked: [URL]) {
    files = files.filter(picked.contains) + picked.filter { !files.contains($0) }
  }
}

/// SwiftUI's own picker does not say what was picked first.
@MainActor final class FilePanel: NSObject, NSOpenSavePanelDelegate {
  private let panel = NSOpenPanel()
  private var order = PickOrder()

  func panelSelectionDidChange(_ sender: Any?) { order.update(panel.urls) }

  /// Nothing when the user changed their mind.
  static func pick(_ types: [UTType]) async -> [URL] {
    let picker = FilePanel()
    let panel = picker.panel
    (panel.allowedContentTypes, panel.allowsMultipleSelection, panel.delegate) = (types, true, picker)
    let answer = if let window = NSApp.keyWindow { await panel.beginSheetModal(for: window) } else { await panel.begin() }
    guard answer == .OK else { return [] }
    picker.order.update(panel.urls)
    return picker.order.files
  }
}
