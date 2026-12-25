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

enum Motion {
  /// Moving from one choice to another. Off when the Mac asks for less motion.
  static func selection(reduced: Bool) -> Animation? { reduced ? nil : .snappy(duration: 0.28) }
}

private struct SelectionMotion<Value: Equatable>: ViewModifier {
  let value: Value
  @Environment(\.accessibilityReduceMotion) private var reduced

  func body(content: Content) -> some View { content.animation(Motion.selection(reduced: reduced), value: value) }
}

extension View {
  func selectionMotion(_ value: some Equatable) -> some View { modifier(SelectionMotion(value: value)) }
}
