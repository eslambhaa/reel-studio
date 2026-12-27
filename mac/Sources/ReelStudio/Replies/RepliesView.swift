import ReelStudioCore
import SwiftUI

struct RepliesView: View {
  let model: AppModel
  let store: ReelStore
  @State private var form: RuleForm?
  @State private var posts: [AccountPost]?
  @State private var failure: String?
  @State private var texts = ReplyTexts()
  @State private var removing: ReplyRule?

  private var replies: Replies { model.replies }

  var body: some View {
    HStack {
      PageHeader(Screen.replies.title, "حد يكتب الكلمة في الكومنتات، والملف يوصله في رسالة.")
      Spacer()
      if replies.state.isWorking {
        Button("رد لريل قديم") { choosePost() }.buttonStyle(PrimaryButton()).disabled(form != nil)
      }
    }
    if let failure { WarningRow(text: failure, isBad: true) }
    RepliesStatus(model: model)
    if form != nil { formCard }
    Card("الكلمات", .reply) { rules }
    Card("نص الرسايل", .edit) { textFields }
    Card("آخر الردود", .clock) { log }
      .task {
        texts = replies.texts
        model.leave = { await saveTexts() }
        await replies.refresh(in: store)
      }
      .onChange(of: replies.texts) { old, new in if texts == old { texts = new } }
      .confirmationDialog(
        "تمسح الرد ده؟", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
        presenting: removing
      ) { rule in
        Button("امسح", role: .destructive) { attempt { try await replies.remove(rule, in: store) } }
      } message: { _ in
        Text("الكومنتات الجديدة على الريل ده مش هيترد عليها.")
      }
  }

  // MARK: Words

  @ViewBuilder private var rules: some View {
    if replies.rules.isEmpty {
      Text("لما تضيف كلمة ورابط لأي ريل، هيظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
    }
    ForEach(replies.rules) { rule in
      if rule.id != replies.rules.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
      row(rule)
    }
  }

  private func row(_ rule: ReplyRule) -> some View {
    let entry = model.entries.first { $0.id == rule.id }
    return HStack(spacing: 12) {
      SwitchRow(
        title: "«\(rule.keyword)»",
        detail: [rule.title, rule.link.host(), rule.followersOnly ? "للمتابعين بس" : "للكل"].compactMap(\.self)
          .joined(separator: "، "),
        isOn: Binding(get: { rule.isOn }, set: { isOn in attempt { try await replies.turn(isOn, rule, in: store) } }))
      if let entry, entry.status != .published {
        // Its reply is part of what gets approved.
        Button("افتح الريل") { Task { await model.show(.reel(entry.id)) } }.buttonStyle(QuietButton())
      } else {
        Button("عدّل") { form = RuleForm(rule) }.buttonStyle(QuietButton()).accessibilityLabel("عدّل رد \(rule.keyword)")
      }
      if entry == nil {
        Button {
          removing = rule
        } label: {
          IconView(.trash, size: 20).foregroundStyle(.token(.badInk)).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.bare(999)).help("امسح").accessibilityLabel("امسح رد \(rule.keyword)")
      }
    }
  }

  private func choosePost() {
    form = RuleForm()
    posts = nil
    Task {
      do { posts = try await replies.posts(in: store) } catch {
        failure = Failure.setup(error)
        form = nil
      }
    }
  }

  @ViewBuilder private var formCard: some View {
    if let form {
      let bound = Binding(get: { self.form ?? form }, set: { self.form = $0 })
      Card(form.title, .edit) {
        if form.isNew { postPicker(bound) }
        LabeledField(title: "الكلمة اللي هيكتبوها", text: bound.keyword, prompt: "مثلًا: إضاءة")
        if ReplyRule.longestKeyword < form.keyword.unicodeScalars.count {
          WarningRow(text: ReelProblem.keywordTooLong.text)
        }
        LabeledField(title: "رابط الملف اللي هيوصلهم", text: bound.link, prompt: "الصق الرابط من Google Drive", isLatin: true)
        if form.linkIsBad { WarningRow(text: Failure.badLink) }
        SwitchRow(title: "الملف للمتابعين بس", detail: "اللي مش متابع هيتطلب منه يتابع الأول", isOn: bound.followersOnly)
        HStack(spacing: 12) {
          Button("احفظ") {
            guard let rule = form.rule else { return }
            attempt {
              try await replies.save(rule, in: store)
              self.form = nil
            }
          }
          .buttonStyle(PrimaryButton()).disabled(form.rule == nil)
          Button("إلغاء") { self.form = nil }.buttonStyle(QuietButton())
        }
      }
    }
  }

  @ViewBuilder private func postPicker(_ form: Binding<RuleForm>) -> some View {
    if let posts {
      if posts.isEmpty { Text("مفيش ريلز على الحساب.").font(.plex(15)).foregroundStyle(.token(.muted)) }
      Picker("الريل", selection: Binding(get: { form.wrappedValue.post?.id }, set: { id in
        form.wrappedValue.post = posts.first { $0.id == id }.map { ($0.id, $0.title) }
      })) {
        Text("اختار الريل").tag(String?.none)
        ForEach(posts) { Text($0.title).tag(Optional($0.id)) }
      }
      .font(.plex(15)).frame(minHeight: 44)
    } else {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("بنجيب ريلز حسابك").font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .frame(minHeight: 44)
    }
  }

  // MARK: Texts

  @ViewBuilder private var textFields: some View {
    LabeledField(
      title: "\(ReplyTexts.Part.publicReplies.title). سيبه فاضي لو مش عايز",
      text: Binding(
        get: { texts.publicReplies.joined(separator: "\n") },
        set: { texts.publicReplies = $0.isEmpty ? [] : $0.components(separatedBy: "\n") }), lines: 3)
    Text("كل سطر رد، وكل مرة بنختار واحد منهم.").font(.plex(13)).foregroundStyle(.token(.muted))
    pair(.opening, $texts.opening, .openingButton, $texts.openingButton)
    pair(.gate, $texts.gate, .gateButton, $texts.gateButton)
    pair(.final, $texts.final, .finalButton, $texts.finalButton)
    ForEach(texts.problems, id: \.self) { WarningRow(text: $0.text) }
    if texts != replies.texts {
      HStack(spacing: 12) {
        Button("احفظ النصوص") { Task { _ = await saveTexts() } }.buttonStyle(QuietButton())
          .disabled(!texts.problems.isEmpty)
        Button("رجّع القديم") { texts = replies.texts }.buttonStyle(QuietButton())
      }
    }
  }

  private func pair(
    _ message: ReplyTexts.Part, _ messageText: Binding<String>, _ button: ReplyTexts.Part, _ buttonText: Binding<String>
  ) -> some View {
    Columns(ratio: 2.4) {
      LabeledField(title: message.title, text: messageText)
      LabeledField(title: button.title, text: buttonText)
    }
  }

  /// false: something is missing, and the page says what.
  private func saveTexts() async -> Bool {
    guard texts != replies.texts else { return true }
    return await replies.save(texts, in: store)
  }

  // MARK: Log

  @ViewBuilder private var log: some View {
    if replies.log.isEmpty {
      Text("أول ما الخدمة ترد على حد، هتلاقيه هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
    }
    LazyVStack(spacing: 0) {
      ForEach(replies.log) { entry in
        if entry.id != replies.log.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\u{2068}@\(entry.username.isEmpty ? "—" : entry.username)\u{2069}").font(.plex(15))
            Text(
              [entry.comment, ArabicDate.text(entry.at, now: model.now)].filter { !$0.isEmpty }.joined(separator: "، ")
            )
            .font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(2)
          }
          Spacer(minLength: 0)
          entry.result.badge
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
      }
    }
  }

  private func attempt(_ work: @escaping () async throws -> Void) {
    Task {
      failure = nil
      do { try await work() } catch { failure = Failure.text(error) }
    }
  }
}

extension AccountPost {
  var title: String {
    let line = caption.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    return line.isEmpty ? "ريل من غير كابشن" : String(line.prefix(60))
  }
}

/// Whether the replies work, and the way out when they do not.
struct RepliesStatus: View {
  let model: AppModel

  var body: some View {
    let words = model.replies.state.words(now: model.now)
    HStack(spacing: 12) {
      IconView(.reply)
      VStack(alignment: .leading, spacing: 0) {
        Text(words.title).font(.plex(15, .semibold))
        Text(words.detail).font(.plex(13)).foregroundStyle(.token(.muted)).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      words.badge
      if let fix = words.fix, model.screen != .settings {
        Button(fix.title) { Task { await model.show(.settings) } }.buttonStyle(QuietButton())
      }
    }
    .foregroundStyle(.token(.fg))
    .padding(.horizontal, 20).padding(.vertical, 14)
    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
    .card()
    .accessibilityElement(children: .contain)
  }
}
