import ReelStudioCore
import SwiftUI

/// A status in words and an icon, never by colour alone.
struct Badge: View {
  let text: String
  let icon: String
  let ground: ColorToken
  let ink: ColorToken

  var body: some View {
    Label(text, systemImage: icon)
      .font(.plex(12, .medium))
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
    case .draft: Badge(text: "مسودة", icon: "pencil", ground: .fill, ink: .muted)
    case .awaitingApproval: Badge(text: "مستني موافقتك", icon: "eye", ground: .warn, ink: .warnInk)
    case .scheduled: Badge(text: "مجدول", icon: "clock", ground: .info, ink: .infoInk)
    case .publishing: Badge(text: "بينزل دلوقتي", icon: "arrow.up", ground: .info, ink: .infoInk)
    case .published: Badge(text: "منشور", icon: "checkmark", ground: .good, ink: .goodInk)
    case .failed: Badge(text: "مانزلش", icon: "xmark", ground: .bad, ink: .badInk)
    case .missed: Badge(text: "فات ميعاده", icon: "moon", ground: .bad, ink: .badInk)
    case .unknown: Badge(text: "راجعه بنفسك", icon: "questionmark", ground: .warn, ink: .warnInk)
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
  var body: some View {
    RoundedRectangle(cornerRadius: 8)
      .fill(.token(.fill))
      .frame(width: 32, height: 42)
      .overlay { Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(.token(.muted)) }
      .accessibilityHidden(true)
  }
}
