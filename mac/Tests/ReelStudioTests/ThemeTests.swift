import AppKit
import Foundation
import Testing

@testable import ReelStudio

let fontsDirectory = URL(filePath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .appending(path: "Sources/ReelStudio/Resources/Fonts")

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
