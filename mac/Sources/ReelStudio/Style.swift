import AppKit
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

extension NSColor {
  static func token(_ token: ColorToken, dark: Bool, theme: AppTheme) -> NSColor {
    let c = token.value(dark: dark, theme: theme)
    return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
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

/// Shows where the keyboard is.
private struct FocusMark: ViewModifier {
  let isOn: Bool
  let radius: CGFloat

  func body(content: Content) -> some View {
    content.overlay {
      if isOn { RoundedRectangle(cornerRadius: radius).strokeBorder(.token(.fg), lineWidth: 2).padding(-3) }
    }
  }
}

extension View {
  /// `radius`: the corners of the marked shape. 999 is a capsule.
  func focusMark(_ isOn: Bool, radius: CGFloat) -> some View { modifier(FocusMark(isOn: isOn, radius: radius + 3)) }
}

/// A button that is only its label.
struct BareButton: ButtonStyle {
  let radius: CGFloat
  @Environment(\.isFocused) private var isFocused
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1).focusMark(
      isFocused, radius: radius
    )
    .focusEffectDisabled()
  }
}

extension ButtonStyle where Self == BareButton {
  static func bare(_ radius: CGFloat) -> BareButton { BareButton(radius: radius) }
}

enum Motion {
  /// Moving from one choice to another. Off when the Mac asks for less motion.
  static func selection(reduced: Bool) -> Animation? { reduced ? nil : .smooth(duration: 0.4) }

  /// The old page leaves first, then the new one settles in, so their words never overlap.
  static func page(reduced: Bool) -> AnyTransition {
    if reduced { return .identity }
    return .asymmetric(
      insertion: .opacity.combined(with: .offset(y: 8)).animation(.smooth(duration: 0.35).delay(0.1)),
      removal: .opacity.animation(.easeOut(duration: 0.12)))
  }
}

private struct SelectionMotion<Value: Equatable>: ViewModifier {
  let value: Value
  @Environment(\.accessibilityReduceMotion) private var reduced

  func body(content: Content) -> some View { content.animation(Motion.selection(reduced: reduced), value: value) }
}

extension View {
  func selectionMotion(_ value: some Equatable) -> some View { modifier(SelectionMotion(value: value)) }
}

/// The words of a choice, blending between their two looks instead of jumping.
struct ChoiceLabel<Label: View>: View {
  let selected: Bool
  @ViewBuilder let label: (Font.Weight) -> Label

  var body: some View {
    ZStack {
      label(.regular).foregroundStyle(.token(.muted)).opacity(selected ? 0 : 1).accessibilityHidden(selected)
      label(.semibold).foregroundStyle(.token(.fg)).opacity(selected ? 1 : 0).accessibilityHidden(!selected)
    }
  }
}
