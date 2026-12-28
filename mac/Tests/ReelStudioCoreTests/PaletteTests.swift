import Foundation
import Testing

@testable import ReelStudioCore

/// theme -> token -> [light, dark]
private func sharedTokens() throws -> [String: [String: [String]]] {
  let data = try Data(contentsOf: repoRoot.appending(path: "shared/design/tokens.json"))
  return try JSONDecoder().decode([String: [String: [String]]].self, from: data)
}

@Test func swiftMatchesTheSharedTokens() throws {
  let shared = try sharedTokens()
  #expect(Set(shared.keys) == Set(AppTheme.allCases.map(\.rawValue)))
  for theme in AppTheme.allCases {
    let tokens = try #require(shared[theme.rawValue])
    #expect(Set(tokens.keys) == Set(ColorToken.allCases.map(\.rawValue)))
    for token in ColorToken.allCases {
      let pair = try #require(tokens[token.rawValue])
      for (index, dark) in [false, true].enumerated() {
        let hex = try #require(UInt32(pair[index].dropFirst(), radix: 16))
        #expect(token.value(dark: dark, theme: theme) == RGBA(hex), "\(theme) \(token) dark: \(dark)")
      }
    }
  }
}

@Test(arguments: AppTheme.allCases, [false, true]) func textIsReadable(theme: AppTheme, dark: Bool) {
  func check(_ text: ColorToken, on ground: ColorToken) {
    let ratio = contrast(text.value(dark: dark, theme: theme), on: ground.value(dark: dark, theme: theme))
    #expect(ratio >= 4.5, "\(text) on \(ground): \(ratio)")
  }
  for ground in [ColorToken.ground, .rail, .card, .fill] {
    check(.fg, on: ground)
    check(.muted, on: ground)
  }
  check(.card, on: .fg)
  check(.chart, on: .card)
  for (ink, ground) in [(ColorToken.infoInk, ColorToken.info), (.warnInk, .warn), (.goodInk, .good), (.badInk, .bad)] {
    check(ink, on: ground)
  }
}

@Test func contrastMatchesKnownExtremes() {
  let (black, white) = (RGBA(0x000000), RGBA(0xFFFFFF))
  #expect(abs(contrast(black, on: white) - 21) < 0.001)
  #expect(contrast(white, on: white) == 1)
}
