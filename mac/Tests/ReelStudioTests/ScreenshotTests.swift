import AppKit
import Foundation
import ReelStudioCore
import SwiftUI
import Testing

@testable import ReelStudio

#if DEBUG  // Demo is not in release builds
  /// Draws the real screens to PNG files for comparing with Figma:
  ///   REELSTUDIO_SHOTS=/some/folder swift test --filter Screenshot
  @MainActor @Suite(.serialized) struct ScreenshotTests {
    nonisolated static let folder = ProcessInfo.processInfo.environment["REELSTUDIO_SHOTS"].map { URL(filePath: $0) }

    @Test(.enabled(if: folder != nil), arguments: ["empty", "home", "error"], [false, true])
    func draw(screen: String, dark: Bool) async throws {
      Theme.registerFonts(in: fontsDirectory)
      let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
      defer { try? FileManager.default.removeItem(at: directory) }
      let model = AppModel {
        if screen == "error" { throw DatabaseError.damaged }
        return try ReelStore(directory: directory)
      }
      if screen == "home" { try await Demo.fill(ReelStore(directory: directory)) }
      await model.load()

      let view = NSHostingView(rootView: RootView(model: model))
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860), styleMask: [.borderless], backing: .buffered,
        defer: false)
      window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      window.contentView = view
      view.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(200))
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: Self.folder!.appending(path: "\(screen)-\(dark ? "dark" : "light").png"))
    }
  }
#endif
