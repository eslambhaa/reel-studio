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

    /// name, theme, size. A name starts with its screen.
    nonisolated static let shots: [(String, AppTheme, CGSize)] =
      AppTheme.allCases.map { ("home-\($0.rawValue)", $0, CGSize(width: 1280, height: 820)) }
      + ["reels", "settings", "empty", "error"].map { ($0, .paper, CGSize(width: 1280, height: 820)) }
      + [
        ("home-small", .paper, CGSize(width: 1000, height: 680)),
        ("settings-small", .mint, CGSize(width: 1000, height: 680)),
      ]

    @Test(.enabled(if: folder != nil), arguments: shots, [false, true])
    func draw(shot: (String, AppTheme, CGSize), dark: Bool) async throws {
      let (name, theme, size) = shot
      Theme.registerFonts(in: fontsDirectory)
      let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
      defer { try? FileManager.default.removeItem(at: directory) }
      let model = AppModel {
        if name == "error" { throw DatabaseError.damaged }
        return try ReelStore(directory: directory)
      }
      if !["empty", "error"].contains(name) { try await Demo.fill(ReelStore(directory: directory)) }
      await model.load()
      model.screen = name.hasPrefix("reels") ? .reels : name.hasPrefix("settings") ? .settings : .home
      let suite = "reelstudio-\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      defaults.set(theme.rawValue, forKey: "theme")

      let view = NSHostingView(rootView: RootView(model: model).defaultAppStorage(defaults))
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height), styleMask: [.borderless],
        backing: .buffered,
        defer: false)
      window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      window.contentView = view
      view.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(200))
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: Self.folder!.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
    }
  }
#endif
