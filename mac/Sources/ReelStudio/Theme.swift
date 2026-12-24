import AppKit
import CoreText
import ReelStudioCore
import SwiftUI

enum Theme {
  enum FontName: String, CaseIterable {
    case regular = "IBMPlexSansArabic-Regular"
    case medium = "IBMPlexSansArabic-Medium"
    case semibold = "IBMPlexSansArabic-SemiBold"
    case bold = "IBMPlexSansArabic-Bold"
  }

  /// A missing font is not fatal: SwiftUI falls back to the system's Arabic font.
  static func registerFonts(in directory: URL? = Bundle.main.resourceURL?.appending(path: "Fonts")) {
    guard let directory else { return }
    for name in FontName.allCases {
      let file = directory.appending(path: "\(name.rawValue).otf")
      CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
    }
  }
}

extension Font {
  static func plex(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    let name: Theme.FontName =
      switch weight {
      case .medium: .medium
      case .semibold: .semibold
      case .bold: .bold
      default: .regular
      }
    return .custom(name.rawValue, size: size)
  }
}

extension Color {
  /// Follows the system's light or dark appearance.
  init(_ token: ColorToken) {
    self.init(
      nsColor: NSColor(name: nil) { appearance in
        let c = token.value(dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
      })
  }
}
