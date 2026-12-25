import SwiftUI

struct EmptyHomeView: View {
  var body: some View {
    VStack(spacing: 8) {
      IconView(.play, size: 44).foregroundStyle(.token(.muted))
      Text("لسه مفيش ريلز").font(.plex(18, .semibold)).foregroundStyle(.token(.fg))
      Text("إضافة الريلز جاية في النسخة الجاية.").font(.plex(15)).foregroundStyle(.token(.muted))
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 72)
    .card()
  }
}
