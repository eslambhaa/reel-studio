import Foundation

public struct RGBA: Equatable, Sendable {
  public let r, g, b, a: Double
  public init(r: Double, g: Double, b: Double, a: Double) {
    (self.r, self.g, self.b, self.a) = (r, g, b, a)
  }

  init(_ hex: UInt32, _ alpha: Double = 1) {
    self.init(
      r: Double(hex >> 16 & 0xFF) / 255, g: Double(hex >> 8 & 0xFF) / 255, b: Double(hex & 0xFF) / 255, a: alpha)
  }
}

/// The user picks one in settings.
public enum AppTheme: String, CaseIterable, Sendable { case paper, grey, mint, rose }

/// The colours of docs/DESIGN-SYSTEM.md. The same values are in shared/design/tokens.json for Windows.
public enum ColorToken: String, CaseIterable, Sendable {
  case ground, rail, card, fill, fg, muted, border
  /// Status colours are the same in every theme. "Ink" is the text on that ground.
  /// The line of a chart, brighter than the ink beside it.
  case chart
  case info, infoInk, warn, warnInk, good, goodInk, bad, badInk

  public func value(dark: Bool, theme: AppTheme) -> RGBA {
    let (light, night) = pair(theme)
    return RGBA(dark ? night : light)
  }

  private func pair(_ theme: AppTheme) -> (UInt32, UInt32) {
    switch (self, theme) {
    case (.ground, .paper): (0xF4EFE6, 0x14120F)
    case (.ground, .grey): (0xECEEF3, 0x101114)
    case (.ground, .mint): (0xE8F0EA, 0x0F1411)
    case (.ground, .rose): (0xF5EAE8, 0x151010)
    case (.rail, .paper): (0xFBF8F2, 0x1B1815)
    case (.rail, .grey): (0xF7F8FC, 0x17181D)
    case (.rail, .mint): (0xF4F9F5, 0x161C18)
    case (.rail, .rose): (0xFBF5F4, 0x1D1616)
    case (.card, .paper): (0xFFFDF9, 0x201D19)
    case (.card, .grey): (0xFDFDFE, 0x1B1D22)
    case (.card, .mint): (0xFCFEFC, 0x1B221D)
    case (.card, .rose): (0xFFFDFC, 0x231B1B)
    case (.fill, .paper): (0xF0EAE0, 0x2D2924)
    case (.fill, .grey): (0xECEDF2, 0x282A31)
    case (.fill, .mint): (0xE6EFE8, 0x28312B)
    case (.fill, .rose): (0xF3E8E5, 0x322727)
    case (.fg, .paper): (0x1F1B16, 0xF3EEE5)
    case (.fg, .grey): (0x17181C, 0xF1F2F5)
    case (.fg, .mint): (0x16201A, 0xEEF4EF)
    case (.fg, .rose): (0x241817, 0xF6ECEB)
    case (.muted, .paper): (0x625A4F, 0xB0A799)
    case (.muted, .grey): (0x5A5E69, 0xA3A7B3)
    case (.muted, .mint): (0x4F5D54, 0xA1ADA4)
    case (.muted, .rose): (0x685250, 0xB9A5A3)
    case (.border, .paper): (0xE5DDD0, 0x35302A)
    case (.border, .grey): (0xDDE0E8, 0x2E3139)
    case (.border, .mint): (0xD5E1D8, 0x2D3730)
    case (.border, .rose): (0xE9DAD6, 0x3A2D2D)
    case (.chart, _): (0x2563EB, 0x7DABFA)
    case (.info, _): (0xE4EEFC, 0x1D2C4A)
    case (.infoInk, _): (0x1E3F8A, 0xA9C6FB)
    case (.warn, _): (0xFBEBD3, 0x3B2A12)
    case (.warnInk, _): (0x7A3E08, 0xF8D08A)
    case (.good, _): (0xDFF2E4, 0x17331F)
    case (.goodInk, _): (0x14532D, 0x9BE5B0)
    case (.bad, _): (0xFBE3E3, 0x3D1B1B)
    case (.badInk, _): (0x7F1D1D, 0xF8B4B4)
    }
  }
}

/// WCAG contrast ratio of two opaque colours, from 1 to 21.
public func contrast(_ first: RGBA, on second: RGBA) -> Double {
  func luminance(_ color: RGBA) -> Double {
    func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
  }
  let (a, b) = (luminance(first), luminance(second))
  return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}
