import Testing

@testable import ReelStudioCore

@Test(arguments: [false, true]) func textIsReadable(dark: Bool) {
  for text in [ColorToken.fg, .fg2, .muted] {
    for ground in [ColorToken.surface, .sheet, .strong] {
      #expect(contrast(text.value(dark: dark), on: ground.value(dark: dark)) >= 4.5, "\(text) on \(ground)")
    }
  }
}

@Test func exactValues() {
  #expect(ColorToken.accent.value(dark: false) == RGBA(r: 0x25 / 255, g: 0x63 / 255, b: 0xEB / 255, a: 1))
  #expect(ColorToken.border.value(dark: true).a == 0.14)
}

@Test func contrastMatchesKnownExtremes() {
  let black = RGBA(r: 0, g: 0, b: 0, a: 1)
  let white = RGBA(r: 1, g: 1, b: 1, a: 1)
  #expect(abs(contrast(black, on: white) - 21) < 0.001)
  #expect(contrast(white, on: white) == 1)
}
