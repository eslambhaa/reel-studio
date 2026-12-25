import ReelStudioCore
import SwiftUI

extension EnvironmentValues {
  @Entry var appTheme = AppTheme.paper
}

/// A design-system colour. Follows the theme and the light or dark appearance around it.
struct TokenStyle: ShapeStyle {
  let token: ColorToken

  func resolve(in environment: EnvironmentValues) -> Color.Resolved {
    let c = token.value(dark: environment.colorScheme == .dark, theme: environment.appTheme)
    return Color.Resolved(red: Float(c.r), green: Float(c.g), blue: Float(c.b), opacity: Float(c.a))
  }
}

extension ShapeStyle where Self == TokenStyle {
  static func token(_ token: ColorToken) -> TokenStyle { TokenStyle(token: token) }
}

extension View {
  func card(_ fill: ColorToken = .card, radius: CGFloat = 22) -> some View {
    background(.token(fill), in: .rect(cornerRadius: radius))
      .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.token(.border)) }
  }
}
