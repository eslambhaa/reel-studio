import ImageIO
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

extension Collection<Platform> {
  /// "إنستجرام وفيسبوك"
  var names: String { Platform.allCases.filter(contains).map(\.title).joined(separator: " و") }
}

extension Platform {
  var title: String {
    switch self {
    case .instagram: "إنستجرام"
    case .facebook: "فيسبوك"
    case .youtube: "يوتيوب"
    case .tiktok: "تيك توك"
    }
  }
}

struct CoverTile: View {
  var picture: URL?
  var icon: CGFloat = 17
  var radius: CGFloat = 10
  var fill = ColorToken.fill
  var ink = ColorToken.muted
  @State private var image: CGImage?

  var body: some View {
    RoundedRectangle(cornerRadius: radius)
      .strokeBorder(.token(.border), lineWidth: fill == .card ? 1 : 0)
      .background(.token(fill), in: .rect(cornerRadius: radius))
      .overlay { IconView(.play, size: icon).foregroundStyle(.token(ink)).opacity(image == nil ? 1 : 0) }
      .overlay {
        if let image {
          // In an overlay, so a wide picture cannot stretch the tile.
          Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            .clipShape(.rect(cornerRadius: radius))
            .allowsHitTesting(false)  // clipping hides the rest of the picture, but does not stop clicks on it
        }
      }
      .contentShape(.rect(cornerRadius: radius))
      .accessibilityHidden(true)
      .task(id: picture) { image = if let picture { await Thumbnails.shared.image(picture) } else { nil } }
  }
}

/// Small pictures, read off the main thread and kept. A cover's file name never gets a second picture.
actor Thumbnails {
  static let shared = Thumbnails()
  private let cache = NSCache<NSURL, CGImage>()

  func image(_ file: URL) -> CGImage? {
    if let image = cache.object(forKey: file as NSURL) { return image }
    let options =
      [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    else { return nil }
    cache.setObject(image, forKey: file as NSURL)
    return image
  }
}

/// Scrolls a page. The bar is drawn over the content, so the scrolling area reaches into the empty space at both sides
/// of the page and the content stays where it was.
struct PageScroll<Content: View>: View {
  private let gutter: CGFloat = 17  // the width of the bar
  @ViewBuilder let content: Content

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) { content }.padding(.horizontal, gutter)
        .padding(.vertical, 3)  // room for the keyboard mark
    }
    .padding(.horizontal, -gutter)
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

/// One button for everything new. What it is comes after.
struct NewReelButton: View {
  let model: AppModel
  @State private var isChoosing = false

  var body: some View {
    Button {
      isChoosing = true
    } label: {
      HStack(spacing: 8) {
        IconView(.add, size: 20)
        Text("ريل جديد")
      }
    }
    .buttonStyle(PrimaryButton())
    .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
      VStack(spacing: 4) {
        choice(.play, "ريل واحد", "فيديو بكابشن وكلمة رد", .newReel)
        choice(.calendar, "كذا ريل", "فيديوهات تتوزّع على الأيام", .batch)
        choice(.image, "كاروسيل", "من صورتين لـ 10 صور", .carousel)
      }
      .padding(10).frame(width: 300).background(.token(.card))
      .environment(\.layoutDirection, .rightToLeft)
    }
  }

  private func choice(_ icon: Icon, _ title: String, _ detail: String, _ screen: Screen) -> some View {
    Button {
      isChoosing = false
      Task { await model.show(screen) }
    } label: {
      HStack(spacing: 12) {
        IconView(icon).frame(width: 40, height: 40).background(.token(.fill), in: .rect(cornerRadius: 12))
        VStack(alignment: .leading, spacing: 0) {
          Text(title).font(.plex(15, .semibold))
          Text(detail).font(.plex(13)).foregroundStyle(.token(.muted))
        }
        Spacer(minLength: 0)
      }
      .foregroundStyle(.token(.fg)).padding(8).contentShape(.rect)
    }
    .buttonStyle(.bare(14)).accessibilityElement(children: .combine)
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
  /// What it does cannot be undone.
  var isDanger = false
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.isFocused) private var isFocused

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.plex(15)).foregroundStyle(.token(isEnabled ? .card : .muted))
      .padding(.horizontal, 20).frame(minHeight: 44)
      .background(.token(!isEnabled ? .fill : isDanger ? .badInk : .fg), in: .capsule)
      .contentShape(.capsule)
      .opacity(configuration.isPressed ? 0.7 : 1)
      .focusMark(isFocused, radius: 999)
      .focusEffectDisabled()
  }
}

struct QuietButton: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.isFocused) private var isFocused

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.plex(15)).foregroundStyle(.token(isEnabled ? .fg : .muted))
      .padding(.horizontal, 20).frame(minHeight: 44)
      .background(.token(.fill), in: .capsule)
      .contentShape(.capsule)
      .opacity(configuration.isPressed ? 0.7 : 1)
      .focusMark(isFocused, radius: 999)
      .focusEffectDisabled()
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
