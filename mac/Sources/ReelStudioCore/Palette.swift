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

/// The colours of the Figma file's "Colors" collection.
public enum ColorToken: String, CaseIterable, Sendable {
  case surface, warm, sheet, strong, fg, fg2, muted, border, accent, onAccent
  case success, successBg, successFg, warn, warnBg, warnFg, danger, dangerBg, dangerFg, infoBg, infoFg

  public func value(dark: Bool) -> RGBA {
    let (light, night) = pair
    return dark ? night : light
  }

  private var pair: (RGBA, RGBA) {
    switch self {
    case .surface: (RGBA(0xFAF6EE), RGBA(0x151311))
    case .warm: (RGBA(0xF2ECE1), RGBA(0x1D1A16))
    case .sheet: (RGBA(0xFDFBF7), RGBA(0x171512))
    case .strong: (RGBA(0xFFFFFF), RGBA(0x1F1C18))
    case .fg: (RGBA(0x1F1B16), RGBA(0xF3EEE5))
    case .fg2: (RGBA(0x544C42), RGBA(0xBEB6AA))
    case .muted: (RGBA(0x786F63), RGBA(0x8E867B))
    case .border: (RGBA(0x1F1B16, 0.12), RGBA(0xF3EEE5, 0.14))
    case .accent: (RGBA(0x2563EB), RGBA(0x3B82F6))
    case .onAccent: (RGBA(0xFFFFFF), RGBA(0xFFFFFF))
    case .success: (RGBA(0x15803D), RGBA(0x4ADE80))
    case .successBg: (RGBA(0x16A34A, 0.12), RGBA(0x22C55E, 0.16))
    case .successFg: (RGBA(0x14532D), RGBA(0x86EFAC))
    case .warn: (RGBA(0xB45309), RGBA(0xFBBF24))
    case .warnBg: (RGBA(0xD97706, 0.13), RGBA(0xFBBF24, 0.16))
    case .warnFg: (RGBA(0x78350F), RGBA(0xFDE68A))
    case .danger: (RGBA(0xDC2626), RGBA(0xF87171))
    case .dangerBg: (RGBA(0xDC2626, 0.11), RGBA(0xF87171, 0.16))
    case .dangerFg: (RGBA(0x7F1D1D), RGBA(0xFCA5A5))
    case .infoBg: (RGBA(0x2563EB, 0.11), RGBA(0x3B82F6, 0.16))
    case .infoFg: (RGBA(0x1E3A8A), RGBA(0x93C5FD))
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
