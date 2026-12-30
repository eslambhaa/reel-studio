import ReelStudioCore
import SwiftUI

/// The words of the replies, beside a phone that shows them. One step is open at a time: the one chosen in the phone.
struct ReplyStudio: View {
  let model: AppModel
  let store: ReelStore
  @State private var step = ReplyStep.file
  @State private var platform = Platform.instagram
  @State private var reel: UUID?
  @State private var picture: CGImage?
  @State private var progress: ReplyProgress?
  @State private var playing: Task<Void, Never>?
  @State private var failure: String?
  @State private var isChoosing = false
  @Environment(\.accessibilityReduceMotion) private var isStill

  private var replies: Replies { model.replies }
  private var texts: ReplyTexts {
    get { replies.typed ?? replies.texts }
    nonmutating set { replies.typed = newValue == replies.texts ? nil : newValue }
  }
  /// The phone has no YouTube in it: there the file goes in a public answer.
  private var rules: [ReplyRule] { replies.rules.filter { $0.onlyPlatform != .youtube } }
  /// The one with a link not saved yet comes first: closing the window forgets `reel`, and what was typed is still its own.
  private var rule: ReplyRule? { [replies.typedLink?.rule, reel].compactMap(\.self).lazy.compactMap { id in rules.first { $0.id == id } }.first ?? rules.first }
  private var entry: ReelEntry? { model.entries.first { $0.id == rule?.id } }
  /// Before a reel is out, its reply is part of what gets approved.
  private var isWaiting: Bool { entry.map { !$0.isOut } ?? false }
  /// Two places for one link would undo each other.
  private var isInForm: Bool { rule != nil && replies.form?.id == rule?.id }
  private var linkIsBad: Bool { replies.typedLink.map { ReplyLink.parse($0.text) == nil } ?? false }
  private var isDirty: Bool { replies.typed != nil || replies.typedLink != nil }

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      editor.padding(20).frame(maxWidth: .infinity)
      stage
    }
    .background(alignment: .trailing) { Rectangle().fill(.token(.fill)).frame(width: Self.stageWidth) }
    .background(.token(.card))
    .clipShape(.rect(cornerRadius: 22))
    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.token(.border)).allowsHitTesting(false) }
    .foregroundStyle(.token(.fg))
    .onChange(of: replies.typed) { stop() }
    .onChange(of: isStill) { stop() }
    .onDisappear { stop() }
    .task(id: rule?.id) {
      let file = entry.flatMap { model.library?.media.picture(of: $0.reel) }
      let found: CGImage? = if let file { await Thumbnails.shared.image(file) } else { nil }
      guard !Task.isCancelled else { return }  // another reel was chosen meanwhile
      picture = found
      if let only = rule?.onlyPlatform { platform = only }
    }
  }

  // MARK: The phone

  private static let stageWidth: CGFloat = 384

  private var stage: some View {
    VStack(spacing: 14) {
      HStack(spacing: 8) {
        choices([Platform.instagram, .facebook], platform, \.title) { platform = $0 }
        choices([false, true], step != .comment, { $0 ? "الرسايل" : "التعليقات" }) { open($0 ? (step == .comment ? .opening : step) : .comment) }
      }
      ReplyPhone(
        texts: texts, asksToFollow: asksToFollow, keyword: rule.map { $0.keyword.isEmpty ? "تمام" : $0.keyword } ?? "الملف", platform: platform,
        account: account, picture: picture, selected: step, progress: progress
      ) { open($0) }
      Button {
        progress == nil ? play() : stop()
      } label: {
        HStack(spacing: 8) {
          IconView(progress == nil ? .play : .close, size: 20)
          Text(progress == nil ? "شغّل المحادثة" : "وقّف")
        }
      }
      .buttonStyle(QuietStageButton())
    }
    .padding(18).frame(width: Self.stageWidth)
  }

  private var asksToFollow: Bool { replies.asksToFollow && rule?.followersOnly ?? true }

  private var account: String {
    guard case .working(let status) = replies.state else { return "حسابك" }
    return (platform == .facebook ? status.facebook : status.username) ?? "حسابك"
  }

  private func choices<Value: Hashable>(_ all: [Value], _ choice: Value, _ title: @escaping (Value) -> String, _ choose: @escaping (Value) -> Void) -> some View {
    Choices(options: all, choice: Binding(get: { choice }, set: { stop(); choose($0) }), title: title, isSmall: true)
  }

  // MARK: Playing

  /// What happens to a follower, one thing at a time.
  private func play() {
    stop()
    guard !isStill else { return open(.opening) }
    let lines = ReplyLine.conversation(texts, asksToFollow: asksToFollow)
    let isAnswered = texts.publicReplies.contains { !$0.allSatisfy(\.isWhitespace) }
    playing = Task {
      @MainActor func show(for seconds: Double, _ change: (inout ReplyProgress) -> Void) async throws {
        var next = progress ?? ReplyProgress()
        try Task.checkCancellation()  // it may have been stopped at the very end of a wait
        change(&next)
        withAnimation(.smooth(duration: 0.4)) { progress = next }
        try await Task.sleep(for: .seconds(seconds))
      }
      do {
        try await show(for: 0.5) { _ in }
        try await show(for: 1) { $0.comments = 1 }
        if isAnswered { try await show(for: 1.3) { $0.comments = 2 } }
        try await show(for: 0.3) { $0.isInMessages = true }
        for (n, line) in lines.enumerated() {
          if line.isTheirs { try await show(for: 0.26) { $0.isPressing = true } } else { try await show(for: 0.65) { $0.isTyping = true } }
          try await show(for: line.isTheirs ? 0.45 : 1.05) { ($0.lines, $0.isTyping, $0.isPressing) = (n + 1, false, false) }
        }
        try Task.checkCancellation()
        step = .file
        progress = nil
      } catch {}  // stopped
    }
  }

  private func stop() {
    playing?.cancel()
    (playing, progress) = (nil, nil)
  }

  private func open(_ next: ReplyStep) {
    stop()
    withAnimation(Motion.selection(reduced: isStill)) { step = next }
  }

  // MARK: The words

  private var editor: some View {
    VStack(alignment: .leading, spacing: 0) {
      chooser
      row(.comment, .reply, "تحت الكومنت", texts.publicReplies.filter { !$0.isEmpty }.joined(separator: "، "), empty: "من غير رد") {
        LabeledField(
          title: "كل سطر رد، وكل مرة بنختار واحد. سيبه فاضي لو مش عايز",
          text: Binding(
            get: { texts.publicReplies.joined(separator: "\n") }, set: { texts.publicReplies = $0.isEmpty ? [] : $0.components(separatedBy: "\n") }), lines: 3)
      }
      row(.opening, .edit, "أول رسالة", texts.opening) {
        LabeledField(title: "النص", text: bound(\.opening))
        button("زرارها", \.openingButton, "بيطلب الملف، من غير لينك")
      }
      line
      SwitchRow(
        title: "اطلب المتابعة الأول", detail: replies.asksToFollow ? "اللي مش متابع تجيله رسالة قبل الملف" : "الملف بيوصل لأي حد على طول",
        isOn: Binding(get: { replies.asksToFollow }, set: { isOn in
          attempt { try await replies.askToFollow(isOn, in: store) }
          open(isOn ? .gate : .file)
        }))
      // With something wrong in it, it stays: hidden, nobody could see what stops the saving.
      if replies.asksToFollow || texts.problems.contains(where: { [.empty(.gate), .empty(.gateButton), .tooLong(.gate), .tooLong(.gateButton)].contains($0) }) {
        row(.gate, .lock, "رسالة طلب المتابعة", texts.gate) {
          LabeledField(title: "النص", text: bound(\.gate))
          button("زرارها", \.gateButton, "بيتأكد إنه تابع، من غير لينك")
        }
      }
      row(.file, .link, "رسالة الملف", texts.final) { file }
      ForEach(texts.problems, id: \.self) { WarningRow(text: $0.text) }
      if let failure { WarningRow(text: failure, isBad: true) }
      if isDirty {
        HStack(spacing: 12) {
          Button("احفظ التعديلات") { attempt { try await save() } }.buttonStyle(QuietButton()).disabled(!texts.problems.isEmpty || linkIsBad)
          Button("رجّع القديم") { (replies.typed, replies.typedLink) = (nil, nil) }.buttonStyle(QuietButton())
        }
        .padding(.top, 14)
      }
    }
  }

  private var line: some View { Rectangle().fill(.token(.border)).frame(height: 1) }

  @ViewBuilder private var chooser: some View {
    if let rule {
      Button {
        isChoosing = true
      } label: {
        reelLine(rule, isBig: true) { IconView(.next, size: 20).rotationEffect(.degrees(90)).foregroundStyle(.token(.muted)) }
      }
      .buttonStyle(.bare(14)).disabled(rules.count < 2 || replies.typedLink != nil)
      .accessibilityLabel("المعاينة على ريل \(rule.title)").help(replies.typedLink == nil ? "اختار ريل تاني" : "احفظ اللينك الأول")
      .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(rules) { other in
              Button {
                (reel, isChoosing) = (other.id, false)
                stop()
              } label: {
                reelLine(other, isBig: false) { if other.id == rule.id { IconView(.check, size: 20) } }
              }
              .buttonStyle(.bare(12))
            }
          }
          .padding(3)
        }
        .frame(width: 420, height: min(CGFloat(rules.count) * 64 + 8, 380)).padding(10).foregroundStyle(.token(.fg)).background(.token(.card))
        .environment(\.layoutDirection, .rightToLeft)
      }
      .padding(.bottom, 10)
    } else {
      Text("ضيف كلمة لأي ريل، وهتلاقيه هنا بصورته ولينك ملفه.").font(.plex(15)).foregroundStyle(.token(.muted)).frame(minHeight: 60)
    }
  }

  private func reelLine(_ rule: ReplyRule, isBig: Bool, @ViewBuilder end: () -> some View) -> some View {
    HStack(spacing: 12) {
      CoverTile(picture: model.entries.first { $0.id == rule.id }.flatMap { model.library?.media.picture(of: $0.reel) })
        .frame(width: isBig ? 42 : 34, height: isBig ? 58 : 46)
      VStack(alignment: .leading, spacing: 0) {
        Text(rule.title).font(.plex(isBig ? 18 : 15, isBig ? .semibold : .regular)).lineLimit(1)
        Text(rule.answersAll ? "أي كومنت يوصّل الملف" : "اللي يكتب «\(rule.keyword)»\(rule.answers == .similar ? " أو شبهها" : "") يوصله الملف").font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1)
      }
      Spacer(minLength: 0)
      end()
    }
    .padding(6).contentShape(.rect)
  }

  private func row(_ id: ReplyStep, _ icon: Icon, _ title: String, _ summary: String, empty: String = "فاضية", @ViewBuilder fields: () -> some View) -> some View {
    let isOpen = step == id
    return VStack(alignment: .leading, spacing: 0) {
      line
      Button { open(id) } label: {
        HStack(spacing: 12) {
          IconView(icon).foregroundStyle(.token(isOpen ? .fg : .muted))
          VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.plex(15, isOpen ? .semibold : .regular))
            if !isOpen { Text(summary.isEmpty ? empty : summary).font(.plex(13)).foregroundStyle(.token(.muted)).lineLimit(1) }
          }
          Spacer(minLength: 0)
          IconView(.next, size: 18).rotationEffect(.degrees(isOpen ? -90 : 90)).foregroundStyle(.token(.muted))
        }
        .frame(minHeight: 60).contentShape(.rect)
      }
      .buttonStyle(.bare(12)).accessibilityValue(isOpen ? "مفتوح" : "مقفول")
      if isOpen { VStack(alignment: .leading, spacing: 10) { fields() }.padding(.leading, 36).padding(.bottom, 18).transition(.opacity) }
    }
  }

  private func button(_ title: String, _ text: WritableKeyPath<ReplyTexts, String>, _ does: String) -> some View {
    HStack(alignment: .bottom, spacing: 12) {
      LabeledField(title: title, text: bound(text)).frame(width: 180)
      Text(does).font(.plex(13)).foregroundStyle(.token(.muted)).frame(height: 46)
    }
  }

  // MARK: The file's message, where the links are

  @ViewBuilder private var file: some View {
    LabeledField(title: "النص", text: bound(\.final))
    if let rule {
      Columns(ratio: 0.55, spacing: 10) {
        LabeledField(title: "الزرار", text: bound(\.finalButton))
        LabeledField(title: "لينك ملف الريل ده", text: link(of: rule), prompt: "الصق الرابط من Google Drive", isLatin: true).disabled(isWaiting || isInForm)
      }
      if linkIsBad { WarningRow(text: Failure.badLink) }
      if isInForm { Text("لينكه مفتوح للتعديل في الكارت اللي فوق.").font(.plex(13)).foregroundStyle(.token(.muted)) }
      if isWaiting, let entry {
        HStack(spacing: 12) {
          Text("الريل لسه مانزلش، فلينكه بيتغيّر من صفحته.").font(.plex(13)).foregroundStyle(.token(.muted))
          Button("افتح الريل") { Task { await model.show(.reel(entry.id)) } }.buttonStyle(QuietButton())
        }
      }
    } else {
      LabeledField(title: "الزرار", text: bound(\.finalButton)).frame(width: 180)
    }
    ForEach(Array(texts.extraButtons.enumerated()), id: \.offset) { n, button in
      HStack(alignment: .bottom, spacing: 4) {
        Columns(ratio: 0.55, spacing: 10) {
          LabeledField(title: n == 0 ? "زرار تاني" : "زرار تالت", text: extra(n, \.title), prompt: "موقعي")
          LabeledField(title: "لينكه، لكل الريلز", text: extra(n, \.link), prompt: "https://", isLatin: true)
        }
        Button { if texts.extraButtons.indices.contains(n) { texts.extraButtons.remove(at: n) } } label: {
          IconView(.trash, size: 20).foregroundStyle(.token(.badInk)).frame(width: 44, height: 46).contentShape(.circle)
        }
        .buttonStyle(.bare(999)).help("امسح الزرار").accessibilityLabel("امسح زرار \(button.title)")
      }
    }
    if texts.extraButtons.count < ReplyTexts.mostExtraButtons {
      Button { texts.extraButtons.append(.init(title: "", link: "")) } label: {
        HStack(spacing: 6) { IconView(.add, size: 18); Text("ضيف زرار") }
      }
      .buttonStyle(QuietButton())
    }
    if !texts.extraButtons.isEmpty, replies.hasNewerService {
      WarningRow(text: "خدمتك أقدم من الزراير الزيادة. شغّلها تاني من صفحة الحسابات عشان تظهر.")
    }
  }

  private func bound(_ text: WritableKeyPath<ReplyTexts, String>) -> Binding<String> {
    Binding(get: { texts[keyPath: text] }, set: { texts[keyPath: text] = $0 })
  }

  /// One can be erased while its field still has the keyboard.
  private func extra(_ n: Int, _ part: WritableKeyPath<ReplyTexts.ExtraButton, String>) -> Binding<String> {
    Binding(
      get: { texts.extraButtons.indices.contains(n) ? texts.extraButtons[n][keyPath: part] : "" },
      set: { if texts.extraButtons.indices.contains(n) { texts.extraButtons[n][keyPath: part] = $0 } })
  }

  private func link(of rule: ReplyRule) -> Binding<String> {
    let saved = rule.link.absoluteString
    return Binding(
      get: { replies.typedLink.flatMap { $0.rule == rule.id ? $0.text : nil } ?? saved },
      set: {
        reel = rule.id  // stays in the phone after it is saved
        replies.typedLink = $0 == saved ? nil : ($0, rule.id)
      })
  }

  private func save() async throws {
    if let typed = replies.typed { try await replies.save(typed, in: store) }
    if replies.typedLink != nil { try await replies.saveLink(in: store) }
  }

  private func attempt(_ work: @escaping () async throws -> Void) {
    Task {
      failure = nil
      do { try await work() } catch { failure = Failure.text(error) }
    }
  }
}

/// Quiet, on a ground that is already the quiet buttons' colour.
private struct QuietStageButton: ButtonStyle {
  @Environment(\.isFocused) private var isFocused
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.plex(15)).foregroundStyle(.token(.fg)).padding(.horizontal, 20).frame(minHeight: 44)
      .background(.token(.card), in: .capsule).contentShape(.capsule).opacity(configuration.isPressed ? 0.7 : 1)
      .focusMark(isFocused, radius: 999).focusEffectDisabled()
  }
}
