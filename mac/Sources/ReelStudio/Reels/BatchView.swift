import ReelStudioCore
import SwiftUI
import UniformTypeIdentifiers

struct BatchView: View {
  let model: AppModel
  @Bindable var form: BatchForm
  let media: MediaStore

  private func pick() { Task { await form.add(await FilePanel.pick([.movie]), in: media) } }

  var body: some View {
    StepPage(model: model) {
      PageHeader("كذا ريل مرة واحدة", "اختار الفيديوهات، والتطبيق يوزّعها على الأيام. مش هينزل حاجة غير لما توافق.")
      if !form.refused.isEmpty { WarningRow(text: "مش قادرين نفتح: \(form.refused.joined(separator: "، ")).") }
      if form.extra > 0 { WarningRow(text: "آخر \(form.extra) فيديو ما اتضافوش: المرة الواحدة لحد \(BatchForm.most). احفظ دول وضيف الباقي.") }
      if form.isUntouched {
        well
      } else {
        HStack(alignment: .top, spacing: 16) {
          videos
          VStack(spacing: 16) {
            Card("المواعيد", .calendar) {
              TimeField(date: $form.start, now: model.now, best: model.bestTime.next(after: model.now))
              Choices(options: [1, 2, 3, 7], choice: $form.everyDays) { days in
                [1: "كل يوم", 2: "يوم ويوم", 3: "كل 3 أيام", 7: "كل أسبوع"][days] ?? ""
              }
            }
            Card("مشترك بينهم", .edit) {
              LabeledField(title: "الكابشن", text: $form.shared.reel.caption, prompt: "ممكن تسيبه فاضي وتكتب لكل ريل لوحده بعدين", lines: 4)
              LabeledField(title: "كلمة الرد", text: $form.shared.reel.replyKeyword.orEmpty, prompt: "اختياري")
                .onChange(of: form.shared.reel.replyKeyword) { if model.site != nil { form.shared.keywordChanged(from: $0, to: $1) } }
              LabeledField(title: "رابط الملف", text: $form.linkText, prompt: "اختياري", isLatin: true)
              if !(form.shared.reel.replyKeyword ?? "").isEmpty || form.shared.reel.answersAll || !form.linkText.isEmpty {
                AnswersRow(answers: $form.shared.reel.answers, keyword: form.shared.reel.replyKeyword ?? "")
              }
              PlatformRows(draft: $form.shared, hasYouTube: model.publisher.channel != nil)
            }
          }
          .frame(width: 400)
        }
      }
    } bar: {
      if form.isSaving || form.isAdding {
        ProgressView().controlSize(.small)
        Text(form.isAdding ? "بنقرا الفيديوهات..." : "بننسخ الفيديوهات...")
      } else {
        Text(summary)
      }
      Spacer()
      if !form.isUntouched { Button("ضيف فيديوهات") { pick() }.buttonStyle(QuietButton()) }
      Button("احفظهم للمراجعة") { Task { await model.saveBatch() } }.buttonStyle(PrimaryButton())
        .disabled(form.isUntouched || form.dates.isEmpty || form.shared.platforms.isEmpty || form.isAdding)
    }
    .disabled(form.isSaving)
  }

  private var summary: String {
    guard !form.isUntouched else { return "لحد \(BatchForm.most) فيديو في المرة." }
    guard let first = form.dates.first, let last = form.dates.last else { return "\(form.items.count) ريل. اختار ميعاد أول واحد." }
    if form.shared.platforms.isEmpty { return "اختار منصة واحدة على الأقل." }
    return form.items.count == 1 ? "ريل واحد، \(ArabicDate.text(first, now: model.now))." : "\(form.items.count) ريل، من \(ArabicDate.day(first)) لحد \(ArabicDate.day(last))."
  }

  private var well: some View {
    VStack(spacing: 10) {
      IconView(.upload, size: 40).foregroundStyle(.token(.muted))
      Text("اختار كل الفيديوهات مرة واحدة").font(.plex(18, .semibold))
      Text("هيترتبوا بأسماء الملفات، وتقدر تغيّر الترتيب.").font(.plex(15)).foregroundStyle(.token(.muted))
      Button("اختار الفيديوهات") { pick() }.buttonStyle(QuietButton())
    }
    .foregroundStyle(.token(.fg))
    .frame(maxWidth: .infinity, minHeight: 360)
    .background(.token(.rail), in: .rect(cornerRadius: 22))
    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.token(.muted), style: StrokeStyle(lineWidth: 2, dash: [7, 5])) }
  }

  private var videos: some View {
    Card("الفيديوهات", .play) {
      let dates = form.dates
      ForEach(Array(form.items.enumerated()), id: \.element.draft.reel.id) { index, item in
        if index > 0 { Rectangle().fill(.token(.border)).frame(height: 1) }
        BatchRow(item: item, number: index + 1, date: dates.indices.contains(index) ? dates[index] : nil, form: form, media: media, now: model.now)
      }
    }
  }
}

private struct BatchRow: View {
  @Bindable var item: NewReel
  let number: Int
  let date: Date?
  let form: BatchForm
  let media: MediaStore
  let now: Date

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Text("\(number)").font(.plex(13, .semibold)).foregroundStyle(.token(.muted)).frame(width: 22)
        LabeledField(title: "عنوان الريل \(number)", text: $item.draft.reel.title, prompt: "عنوان الريل", hidesTitle: true)
        button(.previous, "قدّمه", turned: true) { form.move(item, by: -1) }.disabled(number == 1)
        button(.next, "أخّره", turned: true) { form.move(item, by: 1) }.disabled(number == form.items.count)
        button(.trash, "شيله من القايمة") { form.remove(item, in: media) }
      }
      Text(date.map { ArabicDate.text($0, now: now) } ?? "لسه من غير ميعاد").font(.plex(13)).foregroundStyle(.token(.muted)).padding(.leading, 32)
      ForEach(problems, id: \.self) { WarningRow(text: $0.text) }
      if let failure = item.failure { WarningRow(text: failure, isBad: true) }
    }
    .padding(.vertical, 6)
  }

  /// What is about this video. The rest is said on the reel's own page.
  private var problems: [ReelProblem] {
    form.draft(of: item, at: date).problems(video: item.info, now: now).filter { ![.noTime, .noPlatform].contains($0) }
  }

  private func button(_ icon: Icon, _ name: String, turned: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      IconView(icon, size: 18).rotationEffect(.degrees(turned ? -90 : 0)).frame(width: 36, height: 44).contentShape(.rect)
    }
    .buttonStyle(.bare(12)).help(name).accessibilityLabel("\(name): \(item.draft.reel.title)")
  }
}
