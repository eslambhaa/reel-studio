import AppKit
import Foundation
import ReelStudioCore
import SwiftUI
import Testing

@testable import ReelStudio

let resourcesDirectory = URL(filePath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .appending(path: "Sources/ReelStudio/Resources")
let fontsDirectory = resourcesDirectory.appending(path: "Fonts")

@Test func bundledFontLoadsInEveryWeight() {
  Theme.registerFonts(in: fontsDirectory)
  for name in Theme.FontName.allCases {
    #expect(NSFont(name: name.rawValue, size: 13) != nil, "\(name.rawValue)")
  }
}

@Test func missingFontFolderIsNotACrash() {
  Theme.registerFonts(in: URL(filePath: "/nonexistent-\(UUID())"))
}

@MainActor @Test func topBarLeavesRoomForTheWindowButtons() {
  // An Arabic app on an English Mac has the window's buttons on the left, over the bar's far end.
  #expect(TopBar.endInset(titlebar: .leftToRight) >= 70)
  #expect(TopBar.endInset(titlebar: .rightToLeft) == 12)
}

@Test func anUnknownThemeIsPaper() throws {
  let name = "reelstudio-\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  func themeAtLaunch() -> AppTheme {
    @AppStorage("theme", store: defaults) var theme = AppTheme.paper
    return theme
  }
  defaults.set("mint", forKey: "theme")
  #expect(themeAtLaunch() == .mint)
  defaults.set("neon", forKey: "theme")
  #expect(themeAtLaunch() == .paper)
}

@Test func aTokenFollowsTheThemeAndTheAppearance() {
  var environment = EnvironmentValues()
  environment.appTheme = .rose
  environment.colorScheme = .dark
  let c = ColorToken.ground.value(dark: true, theme: .rose)
  let shown = TokenStyle(token: .ground).resolve(in: environment)
  #expect(abs(Double(shown.red) - c.r) < 0.001 && abs(Double(shown.blue) - c.b) < 0.001)
}
