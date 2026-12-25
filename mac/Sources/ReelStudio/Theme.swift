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

extension Theme.FontName {
  init(_ weight: Font.Weight) {
    self =
      switch weight {
      case .medium: .medium
      case .semibold: .semibold
      case .bold: .bold
      default: .regular
      }
  }
}

extension Font {
  static func plex(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .custom(Theme.FontName(weight).rawValue, size: size)
  }
}

extension NSFont {
  static func plex(_ size: CGFloat, _ weight: Font.Weight = .regular) -> NSFont {
    NSFont(name: Theme.FontName(weight).rawValue, size: size) ?? .systemFont(ofSize: size)
  }
}
