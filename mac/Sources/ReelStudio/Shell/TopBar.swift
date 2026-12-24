import ReelStudioCore
import SwiftUI

struct TopBar: View {
  @Binding var appearance: Appearance
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    HStack {
      Spacer()
      Button {
        appearance = scheme == .dark ? .light : .dark
      } label: {
        Image(systemName: scheme == .dark ? "sun.max" : "moon")
          .foregroundStyle(Color(.fg2))
          .frame(width: 36, height: 36)
          .contentShape(.rect)
          .card(.strong, radius: 10)
      }
      .buttonStyle(.plain)
      .help(label)
      .accessibilityLabel(label)
    }
    .padding(.horizontal, 12)
    .frame(height: 56)
  }

  private var label: String { scheme == .dark ? "المظهر الفاتح" : "المظهر الداكن" }
}
