import SwiftUI

struct EmptyHomeView: View {
  let model: AppModel

  var body: some View {
    VStack(spacing: 8) {
      IconView(.play, size: 44).foregroundStyle(.token(.muted))
      Text("ضيف أول ريل").font(.plex(18, .semibold)).foregroundStyle(.token(.fg))
      Text("حط الفيديو، واكتب الكلمة، والصق رابط الملف. مش هينزل حاجة غير لما توافق.")
        .font(.plex(15)).foregroundStyle(.token(.muted)).padding(.bottom, 8)
      NewReelButton(model: model)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 72)
    .card()
  }
}
