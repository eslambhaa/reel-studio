import ReelStudioCore
import SwiftUI

extension View {
  func card(_ fill: ColorToken = .sheet, radius: CGFloat = 18) -> some View {
    background(Color(fill), in: .rect(cornerRadius: radius))
      .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Color(.border)) }
  }
}

/// A status in words and an icon, never by colour alone.
struct Badge: View {
  let text: String
  let icon: String
  let ground: ColorToken
  let ink: ColorToken

  var body: some View {
    Label(text, systemImage: icon)
      .font(.plex(12, .medium))
      .foregroundStyle(Color(ink))
      .padding(.horizontal, 10)
      .padding(.vertical, 3)
      .background(Color(ground), in: .capsule)
      .fixedSize()
  }
}

extension PostStatus {
  var badge: Badge {
    switch self {
    case .draft: Badge(text: "مسودة", icon: "pencil", ground: .warm, ink: .fg2)
    case .awaitingApproval: Badge(text: "مستني موافقتك", icon: "eye", ground: .warnBg, ink: .warnFg)
    case .scheduled: Badge(text: "مجدول", icon: "clock", ground: .infoBg, ink: .infoFg)
    case .publishing: Badge(text: "بينزل دلوقتي", icon: "arrow.up", ground: .infoBg, ink: .infoFg)
    case .published: Badge(text: "منشور", icon: "checkmark", ground: .successBg, ink: .successFg)
    case .failed: Badge(text: "مانزلش", icon: "xmark", ground: .dangerBg, ink: .dangerFg)
    case .missed: Badge(text: "فات ميعاده", icon: "moon", ground: .dangerBg, ink: .dangerFg)
    case .unknown: Badge(text: "راجعه بنفسك", icon: "questionmark", ground: .warnBg, ink: .warnFg)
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
      .fill(Color(.warm))
      .frame(width: 32, height: 42)
      .overlay { Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(Color(.muted)) }
      .accessibilityHidden(true)
  }
}
