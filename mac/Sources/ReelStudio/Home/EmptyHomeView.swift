import ReelStudioCore
import SwiftUI

struct EmptyHomeView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      PageTitle("أهلًا بيك", "ده بيت ريلزك.")
      VStack(spacing: 12) {
        Image(systemName: "film").font(.system(size: 28)).foregroundStyle(Color(.accent))
          .frame(width: 64, height: 64)
          .background(Color(.infoBg), in: .rect(cornerRadius: 18))
          .accessibilityHidden(true)
        Text("لسه مفيش ريلز").font(.plex(20, .semibold)).foregroundStyle(Color(.fg))
        Text("إضافة الريلز جاية في النسخة الجاية.").font(.plex(13.5)).foregroundStyle(Color(.muted))
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 56)
      .card(.surface)
      Spacer()
    }
    .padding(EdgeInsets(top: 24, leading: 32, bottom: 24, trailing: 32))
  }
}
