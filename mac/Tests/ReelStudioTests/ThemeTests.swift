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
