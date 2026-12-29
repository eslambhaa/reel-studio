import ReelStudioCore
import SwiftUI

extension YouTubeTitle.Problem {
  var text: String {
    switch self {
    case .empty: "اكتب عنوان الأول."
    case .tooLong: "العنوان أطول من \(YouTubeTitle.longest) حرف. قصّره شوية."
    case .marks: "شيل علامتي < و> من العنوان."
    }
  }
}

/// The title as people will see it. It often starts as the name of the file.
struct YouTubeTitleField: View {
  @Binding var title: String

  var body: some View {
    let problem = YouTubeTitle.problem(title)
    VStack(alignment: .leading, spacing: 4) {
      LabeledField(title: "العنوان على يوتيوب", text: $title, prompt: "اكتب عنوان يفهمه الناس")
      Text(problem?.text ?? "\(title.trimmingCharacters(in: .whitespacesAndNewlines).count) من \(YouTubeTitle.longest) حرف")
        .font(.plex(13)).foregroundStyle(.token(problem == nil ? .muted : .warnInk))
    }
  }
}

/// The last look before a reel goes to YouTube.
struct TitleSheet: View {
  let picture: URL?
  /// Where it goes at once. nil: at its time.
  let now: String?
  @State var title: String
  /// nil: not now.
  let answer: (String?) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 2) {
        Text("العنوان ده مظبوط؟").font(.plex(22, .semibold)).accessibilityAddTraits(.isHeader)
        Text("الناس هتشوفه على يوتيوب. عدّله من هنا لو محتاج.\(now.map { " الريل هينزل على \($0) خلال كام دقيقة، ومش هينفع يترجع من هنا." } ?? "")")
          .font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
      }
      HStack(alignment: .top, spacing: 14) {
        CoverTile(picture: picture).frame(width: 64, height: 112)
        YouTubeTitleField(title: $title)
      }
      HStack(spacing: 12) {
        Button(now != nil ? "العنوان مظبوط، انشر" : "العنوان مظبوط، جدول") { answer(title.trimmingCharacters(in: .whitespacesAndNewlines)) }
          .buttonStyle(PrimaryButton()).disabled(YouTubeTitle.problem(title) != nil)
        Button("ارجع") { answer(nil) }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
      }
    }
    .foregroundStyle(.token(.fg)).padding(24).frame(width: 520).background(.token(.card))
    .environment(\.layoutDirection, .rightToLeft)
  }
}
