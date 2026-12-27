import ReelStudioCore
import SwiftUI

/// What is answered besides comments with a word.
struct AutoRepliesFields: View {
  let replies: Replies
  let store: ReelStore
  /// Typed and not saved.
  @State private var typed: String?
  @State private var failure: String?

  var body: some View {
    let auto = replies.auto
    if let failure { WarningRow(text: failure, isBad: true) }
    SwitchRow(
      title: "الكلمة في الرسايل الخاصة", detail: "حد يبعتلك الكلمة في رسالة، والملف يوصله زي الكومنت بالظبط.",
      isOn: Binding(get: { auto.messages }, set: { isOn in change { $0.messages = isOn } }))
    Rectangle().fill(.token(.border)).frame(height: 1)
    SwitchRow(
      title: "رد على باقي الكومنتات", detail: "أي كومنت جديد من غير كلمة ياخد رد من دول، مرة واحدة. الناس كلها هتشوفه.",
      isOn: Binding(get: { auto.comments }, set: { isOn in change { if isOn { $0.turnOnComments(at: .now) } else { $0.comments = false } } }))
    LabeledField(title: "الردود. كل سطر رد، وكل مرة بنختار واحد", text: Binding(get: { typed ?? saved }, set: { typed = $0 == saved ? nil : $0 }), lines: 3)
    if typed != nil {
      if !written.isGood { WarningRow(text: "اكتب من رد لـ \(ReplyTexts.mostPublicReplies) ردود، ومفيش سطر فاضي أو أطول من 300 حرف.") }
      HStack(spacing: 12) {
        Button("احفظ الردود") { change { $0.commentReplies = written.commentReplies } }.disabled(!written.isGood)
        Button("رجّع القديم") { typed = nil }
      }
      .buttonStyle(QuietButton())
    }
  }

  private var saved: String { replies.auto.commentReplies.joined(separator: "\n") }
  private var written: AutoReplies {
    var auto = replies.auto
    auto.commentReplies = (typed ?? saved).components(separatedBy: "\n")
    return auto
  }

  private func change(_ edit: (inout AutoReplies) -> Void) {
    var auto = replies.auto
    edit(&auto)
    Task { [auto] in
      do {
        try await replies.save(auto, in: store)
        failure = nil
        if typed == saved { typed = nil }
      } catch { failure = Failure.text(error) }
    }
  }
}
