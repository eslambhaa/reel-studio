import AppKit
import ReelStudioCore
import SwiftUI

struct ErrorView: View {
  let problem: AppProblem

  var body: some View {
    VStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(.token(.warnInk))
        .accessibilityHidden(true)
      Text("بياناتك زي ما هي، بس مش قادرين نفتحها").font(.plex(20, .semibold)).foregroundStyle(.token(.fg))
      Text(explanation).font(.plex(13.5)).foregroundStyle(.token(.muted)).multilineTextAlignment(.center)
      Button("افتح مكان الملف") {
        if let folder = try? AppModel.dataDirectory() { NSWorkspace.shared.open(folder) }
      }
      .controlSize(.large)
    }
    .frame(maxWidth: 460)
  }

  private var explanation: String {
    switch problem {
    case .damagedData: "ملف البيانات تالف. ما غيّرناش فيه حاجة. ماتمسحهوش، واحتفظ بنسخة من الفولدر كله."
    case .newerData: "البيانات دي اتحفظت بنسخة أحدث من التطبيق. نزّل آخر تحديث وافتحه تاني."
    case .cannotOpen: "اتأكد إن فيه مساحة فاضية على الجهاز، وإن التطبيق مش مفتوح مرتين. هنحاول تاني لوحدنا كل دقيقة."
    }
  }
}
