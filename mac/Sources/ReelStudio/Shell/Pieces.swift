import ReelStudioCore
import SwiftUI

/// A status in words and an icon, never by colour alone.
struct Badge: View {
  let text: String
  let icon: Icon
  let ground: ColorToken
  let ink: ColorToken

  var body: some View {
    HStack(spacing: 5) {
      IconView(icon, size: 15)
      Text(text)
    }
    .font(.plex(13))
    .foregroundStyle(.token(ink))
    .padding(.horizontal, 10)
    .padding(.vertical, 3)
    .background(.token(ground), in: .capsule)
    .fixedSize()
  }
}

extension PostStatus {
  var badge: Badge {
    switch self {
    case .draft: Badge(text: "مسودة", icon: .edit, ground: .fill, ink: .muted)
    case .awaitingApproval: Badge(text: "مستني موافقتك", icon: .eye, ground: .warn, ink: .warnInk)
    case .scheduled: Badge(text: "مجدول", icon: .clock, ground: .info, ink: .infoInk)
    case .publishing: Badge(text: "بينزل دلوقتي", icon: .upload, ground: .info, ink: .infoInk)
    case .published: Badge(text: "منشور", icon: .check, ground: .good, ink: .goodInk)
    case .failed: Badge(text: "مانزلش", icon: .close, ground: .bad, ink: .badInk)
    case .missed: Badge(text: "فات ميعاده", icon: .alert, ground: .bad, ink: .badInk)
    case .unknown: Badge(text: "راجعه بنفسك", icon: .help, ground: .warn, ink: .warnInk)
    }
  }
}

extension Platform {
  var title: String {
    switch self {
    case .instagram: "إنستجرام"
    case .facebook: "فيسبوك"
    }
  }
}

struct CoverTile: View {
  var icon: CGFloat = 17
  var radius: CGFloat = 10
  var fill = ColorToken.fill
  var ink = ColorToken.muted

  var body: some View {
    RoundedRectangle(cornerRadius: radius)
      .strokeBorder(.token(.border), lineWidth: fill == .card ? 1 : 0)
      .background(.token(fill), in: .rect(cornerRadius: radius))
      .overlay { IconView(.play, size: icon).foregroundStyle(.token(ink)) }
      .accessibilityHidden(true)
  }
}

struct PageHeader: View {
  let title: String
  let subtitle: String?

  init(_ title: String, _ subtitle: String? = nil) { (self.title, self.subtitle) = (title, subtitle) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title).font(.plex(28, .semibold)).foregroundStyle(.token(.fg)).accessibilityAddTraits(.isHeader)
      if let subtitle { Text(subtitle).font(.plex(13)).foregroundStyle(.token(.muted)) }
    }
    .padding(.horizontal, 4)
  }
}

struct NewReelButton: View {
  let model: AppModel

  var body: some View {
    Button {
      Task { await model.show(.newReel) }
    } label: {
      HStack(spacing: 8) {
        IconView(.add, size: 20)
        Text("ريل جديد")
      }
    }
    .buttonStyle(PrimaryButton())
  }
}

struct Card<Content: View>: View {
  let title: String
  let icon: Icon
  @ViewBuilder let content: Content

  init(_ title: String, _ icon: Icon, @ViewBuilder content: () -> Content) {
    (self.title, self.icon, self.content) = (title, icon, content())
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        IconView(icon)
        Text(title).font(.plex(18, .semibold)).accessibilityAddTraits(.isHeader)
      }
      content
    }
    .foregroundStyle(.token(.fg))
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(20)
    .card()
  }
}

/// One per page, for the step that matters.
struct PrimaryButton: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.plex(15)).foregroundStyle(.token(isEnabled ? .card : .muted))
      .padding(.horizontal, 20).frame(minHeight: 44)
      .background(.token(isEnabled ? .fg : .fill), in: .capsule)
      .contentShape(.capsule)
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}

struct QuietButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.plex(15)).foregroundStyle(.token(.fg))
      .padding(.horizontal, 20).frame(minHeight: 44)
      .background(.token(.fill), in: .capsule)
      .contentShape(.capsule)
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}

/// Two cards side by side with equal heights.
struct Columns: Layout {
  var ratio: CGFloat = 1.4
  var spacing: CGFloat = 16

  private func widths(_ total: CGFloat) -> [CGFloat] {
    let first = (total - spacing) * ratio / (ratio + 1)
    return [first, total - spacing - first]
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 800, height: 0)).width
    let heights = zip(subviews, widths(width)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
    return CGSize(width: width, height: heights.max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX
    for (view, width) in zip(subviews, widths(bounds.width)) {
      view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
      x += width + spacing
    }
  }
}
