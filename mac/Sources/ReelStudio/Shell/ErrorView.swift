import AppKit
import ReelStudioCore
import SwiftUI

struct ErrorView: View {
  let problem: AppProblem

  var body: some View {
    VStack(spacing: 12) {
      IconView(.alert, size: 40).foregroundStyle(.token(.warnInk))
      Text("بياناتك زي ما هي، بس مش قادرين نفتحها").font(.plex(18, .semibold)).foregroundStyle(.token(.fg))
      Text(explanation).font(.plex(15)).foregroundStyle(.token(.muted)).multilineTextAlignment(.center)
      Button("افتح مكان الملف") {
        if let folder = try? AppModel.dataDirectory() { NSWorkspace.shared.open(folder) }
      }
      .buttonStyle(QuietButton())
    }
    .frame(maxWidth: 460)
    .padding(32)
    .card()
  }

  private var explanation: String {
    switch problem {
    case .damagedData: "ملف البيانات تالف. ما غيّرناش فيه حاجة. ماتمسحهوش، واحتفظ بنسخة من الفولدر كله."
    case .newerData: "البيانات دي اتحفظت بنسخة أحدث من التطبيق. نزّل آخر تحديث وافتحه تاني."
    case .cannotOpen: "اتأكد إن فيه مساحة فاضية على الجهاز، وإن التطبيق مش مفتوح مرتين. هنحاول تاني لوحدنا كل دقيقة."
    }
  }
}
