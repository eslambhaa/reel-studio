import ReelStudioCore
import SwiftUI

struct EmptyHomeView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      PageTitle("أهلًا بيك", "ده بيت ريلزك.")
      VStack(spacing: 12) {
        Image(systemName: "film").font(.system(size: 28)).foregroundStyle(.token(.fg))
          .frame(width: 64, height: 64)
          .background(.token(.info), in: .rect(cornerRadius: 18))
          .accessibilityHidden(true)
        Text("لسه مفيش ريلز").font(.plex(20, .semibold)).foregroundStyle(.token(.fg))
        Text("إضافة الريلز جاية في النسخة الجاية.").font(.plex(13.5)).foregroundStyle(.token(.muted))
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 56)
      .card(.ground)
      Spacer()
    }
    .padding(EdgeInsets(top: 24, leading: 32, bottom: 24, trailing: 32))
  }
}
