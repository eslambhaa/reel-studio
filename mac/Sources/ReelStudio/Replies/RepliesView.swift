import ReelStudioCore
import SwiftUI

struct RepliesView: View {
  let model: AppModel
  let store: ReelStore
  @State private var failure: String?
  @State private var isStuck = false
  @State private var forgetting: String?
  @State private var removing: ReplyReel?
  @State private var isClosing = false
  @State private var part = Part.words
  @State private var search = ""
  @State private var showsAll = false
  @State private var showsWholeLog = false

  private var replies: Replies { model.replies }
  private var form: RuleForm? {
    get { replies.form }
    nonmutating set { replies.form = newValue }
  }

  enum Part: CaseIterable {
    case words, auto, log
    var title: String {
      switch self {
      case .words: "الكلمات"
      case .auto: "ردود لوحدها"
      case .log: "آخر الردود"
      }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) { if let form { editor(form) } else { list } }  // not a Group: what follows is for the page, once
      .task {
        model.leave = {
          if await saveTexts() { return true }
          isStuck = true
          return false
        }
        await replies.refresh(in: store)
      }
      .alert("نصوص الرسايل لسه ما اتحفظتش", isPresented: $isStuck) {
        Button("كمّل تعديل", role: .cancel) {}
        Button("سيب التعديل", role: .destructive) { (replies.typed, replies.typedAuto) = (nil, nil) }
      } message: {
        Text(replies.typedProblem ?? "الحفظ مانفعش. جرّب تاني.")
      }
      .confirmationDialog(
        "تمسح بيانات @\(forgetting ?? "")؟", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
        presenting: forgetting
      ) { username in
        Button("امسح", role: .destructive) {
          attempt(words: Failure.setup) { try await replies.forget(username, in: store) }
        }
      } message: { _ in
        Text("اسمه وكومنتاته هيتمسحوا من الخدمة ومن الجهاز. مش هينفع ترجّعهم.")
      }
      .confirmationDialog(
        "تمسح الرد ده؟", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
        presenting: removing
      ) { reel in
        Button("امسح", role: .destructive) { attempt {
            try await replies.remove(reel.rules, in: store)
            form = nil
          } }
      } message: { _ in
        Text("الكومنتات الجديدة على الريل ده مش هيترد عليها.")
      }
      .confirmationDialog("تسيب التعديل؟", isPresented: $isClosing) {
        Button("سيب التعديل", role: .destructive) { (form, replies.typed) = (nil, nil) }
        Button("كمّل تعديل", role: .cancel) {}
      } message: {
        Text("اللي كتبته هنا لسه ما اتحفظش.")
      }
      .onDisappear { if form?.isChanged == false, replies.typed == nil { form = nil } }  // only looked at
  }

  @ViewBuilder private var list: some View {
    HStack {
      PageHeader(Screen.replies.title, "حد يكتب الكلمة في الكومنتات، والملف يوصله في رسالة.")
      Spacer()
      if replies.state.isConnected {
        Button("رد لريل قديم") { form = RuleForm() }.buttonStyle(QuietButton())
        Button("رد جديد") { form = RuleForm(forNewest: true) }.buttonStyle(PrimaryButton())
      }
    }
    if let failure { WarningRow(text: failure, isBad: true) }
    RepliesStatus(model: model)
    Choices(options: Part.allCases, choice: $part, title: \.title)
    switch part {
    case .words: Card("الكلمات", .reply) { words }
    case .auto: Card("ردود لوحدها", .bell) { AutoRepliesFields(replies: replies, store: store) }
    case .log: Card("آخر الردود", .clock) { log }
    }
  }

  // MARK: Words

  private static let shortList = 7

  @ViewBuilder private var words: some View {
    let all = ReplyReel.group(replies.rules, own: Set(model.entries.map(\.id))), found = all.filter { $0.matches(search) }
    if all.isEmpty {
      Text("لما تضيف كلمة ورابط لأي ريل، هيظهر هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
    }
    if all.count > Self.shortList || !search.isEmpty { LabeledField(title: "دوّر بالكلمة أو اسم الريل", text: $search, prompt: "دوّر بالكلمة أو اسم الريل", hidesTitle: true) }
    if found.isEmpty && !all.isEmpty { Text("مفيش رد بالاسم ده.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8) }
    let isShort = !showsAll && search.allSatisfy(\.isWhitespace)
    LazyVStack(spacing: 0) {
      ForEach(isShort ? Array(found.prefix(Self.shortList)) : found) { reel in
        if reel.id != found.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
        row(reel)
      }
    }
    if search.allSatisfy(\.isWhitespace), all.count > Self.shortList {
      Button(showsAll ? "اعرض أقل" : "اعرض الكل (\(all.count))") { showsAll.toggle() }.buttonStyle(QuietButton())
    }
  }

  private func row(_ reel: ReplyReel) -> some View {
    let (rule, entry) = (reel.first, model.entries.first { $0.id == reel.id })
    let places = reel.platforms.isEmpty ? (entry?.posts.map(\.platform) ?? []).filter { $0 != .tiktok } : reel.platforms
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 14) {
        Button {
          // Until it is out, its reply is part of what gets approved.
          if let entry, !entry.isOut { Task { await model.show(.reel(entry.id)) } } else { form = RuleForm(reel.rules) }
        } label: {
          HStack(spacing: 14) {
            Text(rule.keyword.isEmpty ? "أي كومنت" : rule.keyword).font(.plex(15, .semibold)).lineLimit(1).frame(width: 110, alignment: .leading)
            Text(rule.title.fromTheRight).font(.plex(15)).foregroundStyle(.token(.muted)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if rule.answers != .word, !rule.keyword.isEmpty { Text(rule.answers.title).font(.plex(13)).foregroundStyle(.token(.muted)) }
            HStack(spacing: 6) { ForEach(places, id: \.self) { IconView($0.icon, size: 18) } }.foregroundStyle(.token(.muted))
          }
          .opacity(reel.isOn ? 1 : 0.55).frame(minHeight: 52).contentShape(.rect)
        }
        .buttonStyle(.bare(12))
        .accessibilityLabel("رد \(rule.name)، \(rule.title)، \(places.map(\.title).joined(separator: " و"))").accessibilityHint("يفتح الرد")
        Toggle(isOn: Binding(get: { reel.isOn }, set: { isOn in attempt { try await replies.turn(isOn, reel.rules, in: store) } })) { EmptyView() }
          .toggleStyle(PillToggle()).fixedSize().accessibilityLabel("رد \(rule.name)، \(rule.title)")
      }
      if let off = entry == nil ? reel.platforms.first(where: { $0 == .youtube ? replies.youTube == .off : $0 == .facebook && replies.facebook == .off }) : nil {
        WarningRow(text: "ردود \(off.title) مقفولة. افتحها من مميزات زيادة في الإعدادات.")
      } else if replies.serviceVersion < rule.answers.neededService {
        WarningRow(text: "خدمتك أقدم من «\(rule.answers.title)». حدّثها من صفحة الحسابات.")
      } else if reel.rules.contains(where: { replies.refused.contains($0.id) }) {
        WarningRow(text: "الخدمة مش قابلة الكلمة أو الرابط، فالرد ده مش شغال. عدّلهم.", isBad: true)
      }
    }
  }

  // MARK: One reply

  @ViewBuilder private func editor(_ form: RuleForm) -> some View {
    let bound = Binding(get: { self.form ?? form }, set: { if self.form != nil { self.form = $0 } })
    HStack(spacing: 12) {
      Button("رجوع") { close() }.buttonStyle(QuietButton())
      PageHeader(form.title.fromTheRight, form.isNew ? nil : form.platforms.map(\.title).joined(separator: " و"))
      Spacer(minLength: 0)
    }
    if let failure { WarningRow(text: failure, isBad: true) }
    if form.isOnlyYouTube {
      Card("الكلمة", .look) { RuleFields(model: model, store: store, form: bound) }
    } else {
      ReplyStudio(model: model, store: store, form: bound)
    }
    HStack(spacing: 12) {
      Button("احفظ") { attempt { try await save() } }.buttonStyle(PrimaryButton()).disabled(!canSave)
      Button("إلغاء") { close() }.buttonStyle(QuietButton())
      Spacer(minLength: 0)
      if !form.isNew, !model.entries.contains(where: { $0.id == form.id }) {
        Button("امسح الرد") { removing = ReplyReel(rules: form.old) }.buttonStyle(QuietButton())
          .disabled(form.isChanged || replies.typed != nil)  // what is typed here is not lost with it
      }
    }
  }

  private var canSave: Bool {
    guard let form, replies.typed?.problems.isEmpty != false else { return false }
    return form.isNew || form.isChanged ? form.rule != nil : replies.typed != nil
  }

  private func save() async throws {
    guard let form else { return }
    if let typed = replies.typed { try await replies.save(typed, in: store) }
    if form.isNew || form.isChanged { try await replies.save(form, in: store) }
    self.form = nil
  }

  private func close() {
    if form?.isChanged == true || replies.typed != nil { isClosing = true } else { form = nil }
  }

  /// false: something is missing, and the page says what.
  private func saveTexts() async -> Bool {
    do {
      try await replies.saveTyped(in: store)
      return true
    } catch { return false }
  }

  // MARK: Log

  /// People, not messages: a request to follow and a file are part of the same line.
  private static let shortLog = 6

  @ViewBuilder private var log: some View {
    let visits = ReplyVisit.group(replies.log)
    if visits.isEmpty {
      Text("أول ما الخدمة ترد على حد، هتلاقيه هنا.").font(.plex(15)).foregroundStyle(.token(.muted)).padding(.vertical, 8)
    }
    if showsWholeLog {
      // A height of its own, so the page stays as long as it is whatever comes.
      ScrollView { lines(visits).padding(3) }.frame(height: 420)
    } else {
      lines(Array(visits.prefix(Self.shortLog)))
    }
    if showsWholeLog || visits.count > Self.shortLog {
      Button(showsWholeLog ? "آخر \(Self.shortLog) بس" : "كل الردود") { showsWholeLog.toggle() }.buttonStyle(QuietButton())
    }
  }

  private func lines(_ visits: [ReplyVisit]) -> some View {
    LazyVStack(spacing: 0) {
      ForEach(visits) { visit in
        if visit.id != visits.first?.id { Rectangle().fill(.token(.border)).frame(height: 1) }
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\u{2068}\(visit.last.username.isEmpty ? "حد من غير اسم" : "@" + visit.last.username.drop { $0 == "@" })\u{2069}").font(.plex(15))
            Text([visit.comment, ArabicDate.text(visit.last.at, now: model.now)].filter { !$0.isEmpty }.joined(separator: "، "))
              .font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1)
          }
          Spacer(minLength: 0)
          visit.last.result.badge
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .contextMenu {
          if !visit.last.username.isEmpty { Button("امسح بيانات @\(visit.last.username)…", role: .destructive) { forgetting = visit.last.username } }
        }
      }
    }
  }

  private func attempt(
    words: @escaping (any Error) -> String = Failure.text, _ work: @escaping () async throws -> Void
  ) {
    Task {
      failure = nil
      do { try await work() } catch { failure = words(error) }
    }
  }
}

/// What a comment has to say, and what it brings.
struct RuleFields: View {
  let model: AppModel
  let store: ReelStore
  @Binding var form: RuleForm
  @State private var posts: [AccountPost]?
  @State private var failure: String?

  private var replies: Replies { model.replies }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if form.isNew {
        let places = [Platform.instagram] + (replies.facebook != .off ? [.facebook] : []) + (replies.youTube != .off ? [.youtube] : [])
        if places.count > 1 { Choices(options: places, choice: $form.platform, title: \.title, isSmall: true) }
        postPicker
      }
      LabeledField(title: "الكلمة اللي هيكتبوها", text: $form.keyword, prompt: "مثلًا: إضاءة")
      if ReplyRule.longestKeyword < form.keyword.unicodeScalars.count { WarningRow(text: ReelProblem.keywordTooLong.text) }
      LabeledField(title: "رابط الملف اللي هيوصلهم", text: $form.link, prompt: "الصق الرابط من Google Drive", isLatin: true)
      if form.linkIsBad { WarningRow(text: Failure.badLink) }
      if form.isOnlyYouTube {
        Text("الرد بينزل تحت الكومنت باسم قناتك، والرابط بيبان للكل.").font(.plex(13)).foregroundStyle(.token(.muted))
      } else if replies.asksToFollow {
        SwitchRow(title: "الملف للمتابعين بس", detail: "اللي مش متابع هيتطلب منه يتابع الأول", isOn: $form.followersOnly)
      }
      AnswersRow(answers: $form.answers, keyword: form.keyword)
    }
    .task(id: form.platform) { if form.isNew { await load() } }
  }

  @ViewBuilder private var postPicker: some View {
    if let failure {
      WarningRow(text: failure, isBad: true)
      Button("جرّب تاني") { Task { await load() } }.buttonStyle(QuietButton())
    } else if let posts {
      if posts.isEmpty {
        Text("مفيش فيديوهات على الحساب.").font(.plex(15)).foregroundStyle(.token(.muted)).frame(minHeight: 44)
      } else {
        PostPicker(posts: posts, choice: Binding(get: { form.post?.id }, set: { id in form.isPicked = true; form.post = posts.first { $0.id == id }.map { ($0.id, $0.title) } }))
      }
    } else {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("بنجيب فيديوهات حسابك").font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .frame(minHeight: 44)
    }
  }

  private func load() async {
    (posts, failure) = (nil, nil)
    let platform = form.platform
    do {
      let found =
        switch platform {
        case .youtube: try await replies.videos()
        case .facebook: try await replies.pagePosts(in: store)
        default: try await replies.posts(in: store)
        }
      guard platform == form.platform else { return }  // another list is on its way
      posts = found
      // With an answer already, a second one would never be used.
      let answered = Set(replies.rules.flatMap { $0.mediaIDs + $0.videoIDs + $0.pageIDs })
      if form.isForNewest, form.post == nil { form.post = found.first { !answered.contains($0.id) }.map { ($0.id, $0.title) } }
    } catch {
      guard !Task.isCancelled, platform == form.platform else { return }
      failure = platform == .youtube ? "مش قادرين نجيب فيديوهات قناتك دلوقتي. جرّب تاني، ولو فضلت كده اربط القناة تاني." : Failure.setup(error)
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
      if model.replies.hasNewerService {
        Badge(text: "فيه تحديث للخدمة", icon: .info, ground: .info, ink: .infoInk)
      }
      if let fix = words.fix ?? (model.replies.hasNewerService ? .install : nil), model.screen != .accounts {
        Button(fix.title) { Task { await model.open(fix) } }.buttonStyle(QuietButton())
      }
    }
    .foregroundStyle(.token(.fg))
    .padding(.horizontal, 20).padding(.vertical, 14)
    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
    .card()
    .accessibilityElement(children: .contain)
  }
}
