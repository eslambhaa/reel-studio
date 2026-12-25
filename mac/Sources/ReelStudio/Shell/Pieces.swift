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
  var body: some View {
    RoundedRectangle(cornerRadius: 8)
      .fill(.token(.fill))
      .frame(width: 32, height: 42)
      .overlay { IconView(.play, size: 16).foregroundStyle(.token(.muted)) }
      .accessibilityHidden(true)
  }
}
