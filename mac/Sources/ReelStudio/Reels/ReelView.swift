import AVKit
import ReelStudioCore
import SwiftUI
import UniformTypeIdentifiers

struct ReelView: View {
  let model: AppModel
  @State private var editor: ReelEditor
  @State private var isPickingTime = false
  @State private var titleHasFocus = false
  @State private var time = Date.now
  @State private var isDeleting = false
  @State private var isPublishing = false
  @State private var isChoosingCover = false
  @State private var isRemoving = false
  private enum Going: Identifiable {
    case planned, now
    var id: Self { self }
  }
  /// Its title is being looked at, because it goes to YouTube.
  @State private var checking: Going?

  init(model: AppModel, entry: ReelEntry, library: Library) {
    self.model = model
    _editor = State(initialValue: model.editor(for: entry, in: library))
  }

  /// Another one is open in the form that this one needs.
  @State private var formIsTaken = false

  var body: some View {
    let problems = editor.videoIsLoaded ? editor.problems(at: model.now) : []
    StepPage(model: model) {
      header
      if let failure = editor.failure { WarningRow(text: failure, isBad: true) }
      if formIsTaken { WarningRow(text: "فيه واحد تاني بتكتبه ولسه ما اتحفظش. احفظه الأول، وبعدها عدّل ده.") }
      if editor.entry.status == .missed && !editor.isLocked {
        WarningRow(text: "الميعاد عدّى بأكتر من ساعتين والريل مانزلش. اختار ميعاد جديد ووافق، أو انشره دلوقتي.", isBad: true)
      }
      if editor.canUnlock && problems.contains(.noVideo) {
        WarningRow(text: "نسخة الفيديو مش موجودة، فالريل مش هينزل. امسحه وضيفه تاني.", isBad: true)
      }
      if !editor.isLocked {
        if editor.linkIsBad { WarningRow(text: Failure.badLink) }
        // The missing time is said in the bar, beside its button.
        ForEach(problems.filter { $0 != .noTime }, id: \.self) { WarningRow(text: $0.text) }
      }
      HStack(alignment: .top, spacing: 16) {
        VStack(spacing: 12) {
          if editor.entry.reel.isCarousel {
            Slides(files: editor.entry.reel.slides.map(editor.library.media.url))
          } else {
            ReelPlayer(video: editor.videoURL, picture: editor.library.media.picture(of: editor.entry.reel))
          }
          if !editor.isLocked && !editor.entry.reel.isCarousel {
            Button {
              isChoosingCover = true
            } label: {
              HStack(spacing: 8) {
                IconView(.image, size: 20)
                Text("غيّر الغلاف")
              }
            }
            .buttonStyle(QuietButton())
          }
        }
        .frame(width: 300)
        VStack(spacing: 16) {
          Group {
          Card("الكابشن", .edit) {
            LabeledField(
              title: "الكابشن", text: $editor.draft.reel.caption, prompt: "اكتب الكلام اللي هينزل مع الريل", lines: 5,
              hidesTitle: true)
            Text("\(editor.draft.reel.caption.utf16.count) من \(ReelDraft.captionLimit) حرف")
              .font(.plex(13)).foregroundStyle(.token(.muted))
            if !editor.isLocked { CaptionSuggestion(draft: $editor.draft) }
            OtherCaptions(draft: $editor.draft)
          }
          Card("الرد على الكومنتات", .reply) {
            LabeledField(
              title: "الكلمة اللي هيكتبوها", text: $editor.draft.keyword(on: model.site, hasLink: editor.draft.reel.replyLink != nil), prompt: "مثلًا: إضاءة")
            LabeledField(
              title: "رابط الملف", text: $editor.linkText, prompt: "الصق الرابط من Google Drive", isLatin: true)
            SwitchRow(
              title: "الملف للمتابعين بس", detail: "اللي مش متابع هيتطلب منه يتابع الأول",
              isOn: $editor.draft.reel.followersOnly)
            AnswersRow(answers: $editor.draft.reel.answers, keyword: editor.draft.reel.replyKeyword ?? "")
          }
          }
          .disabled(editor.isLocked)
          Card("ينزل فين", .upload) {
            if editor.isLocked {
              PublishRows(model: model, entry: editor.entry, library: editor.library)
            } else {
              ForEach(editor.entry.posts.compactMap(\.failureText), id: \.self) { WarningRow(text: $0, isBad: true) }
              if editor.entry.reel.isCarousel {
                Note("الكاروسيل بينزل على إنستجرام بس.")
              } else {
              PlatformRows(draft: $editor.draft, hasYouTube: model.publisher.channel != nil)
              }
            }
            PublishExtras(draft: $editor.draft).disabled(editor.isLocked)
          }
        }
      }
    } bar: {
      IconView(editor.isLocked ? .lock : .clock)
      Text(barText)
      Spacer()
      if editor.canUnlock {
        Button("عدّل") { act { await editor.unlock(at: .now) } }.buttonStyle(QuietButton())
          .disabled(editor.isWorking)
      } else if !editor.isLocked {
        Button(editor.draft.scheduledAt == nil ? "اختار الميعاد" : "غيّر الميعاد") {
          time = TimeField.start(saved: editor.draft.scheduledAt, now: .now)
          isPickingTime = true
        }
        .buttonStyle(QuietButton())
        .popover(isPresented: $isPickingTime) {
          TimePicker(
            date: $editor.draft.scheduledAt, choice: $time, isPicking: $isPickingTime, best: model.bestTime.next(after: model.now))
        }
        Button("انشر دلوقتي") { if editor.draft.platforms.contains(.youtube) { checking = .now } else { isPublishing = true } }.buttonStyle(QuietButton())
          .disabled(!editor.canPublishNow(at: model.now) || !editor.draft.platforms.contains(where: \.isAutomatic))
        Button("وافق وجدول") { if editor.draft.platforms.contains(.youtube) { checking = .planned } else { act { await editor.approve(at: .now) } } }
          .buttonStyle(PrimaryButton())
          .disabled(!editor.canApprove(at: model.now))
      }
    }
    .task { await editor.loadVideo() }
    .onAppear {
      model.leave = { [model, editor] in
        guard await editor.finish() else { return false }
        await model.load()
        return true
      }
    }
    .onChange(of: editor.isLocked) { titleHasFocus = false }
    .onChange(of: model.now) { Task { await editor.refresh() } }
    .sheet(isPresented: $isRemoving) {
      DeleteSheet(model: model, entry: editor.entry, library: editor.library, forget: { await editor.delete(isOut: true) }) { isRemoving = false }
    }
    .sheet(item: $checking) { going in
      TitleSheet(picture: editor.library.media.picture(of: editor.entry.reel), now: going == .now ? editor.draft.platforms.filter(\.isAutomatic).names : nil, title: editor.draft.reel.title) { title in
        checking = nil
        guard let title else { return }
        editor.draft.reel.title = title
        act { await editor.approve(at: .now, immediately: going == .now) }
      }
    }
    .confirmationDialog("تنشر «\(editor.entry.reel.title)» دلوقتي؟", isPresented: $isPublishing) {
      Button("انشر على \(editor.draft.platforms.filter(\.isAutomatic).names)") { act { await editor.approve(at: .now, immediately: true) } }
      Button("إلغاء", role: .cancel) {}
    } message: {
      Text("هينزل للناس خلال كام دقيقة، ومش هينفع يترجع من هنا.")
    }
    .confirmationDialog("تمسح «\(editor.entry.reel.title)»؟", isPresented: $isDeleting) {
      Button("امسح الريل", role: .destructive) {
        Task { if await editor.delete() { await model.load() } }
      }
      Button("إلغاء", role: .cancel) {}
    } message: {
      Text("نسخة الفيديو اللي في التطبيق هتروح لسلة المهملات. الفيديو الأصلي عندك مش هيتلمس.")
    }
    .fileImporter(isPresented: $isChoosingCover, allowedContentTypes: [.image]) { result in
      if case .success(let file) = result { Task { await editor.chooseCover(file) } }
    }
  }

  private var header: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 0) {
        if editor.isLocked {
          Text(editor.entry.reel.title).font(.plex(28, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
        } else {
          ArabicTextField(
            title: "عنوان الريل", text: $editor.draft.reel.title, prompt: "عنوان الريل", size: 28, weight: .semibold,
            onFocus: { titleHasFocus = $0 }
          )
          .frame(maxWidth: .infinity)
          .focusMark(titleHasFocus, radius: 8)
        }
        Text(subtitle).font(.plex(13)).foregroundStyle(.token(.muted))
      }
      .foregroundStyle(.token(.fg))
      Spacer()
      editor.entry.posts.badge
      if !editor.isLocked {
        Button {
          Task { formIsTaken = await !model.openForm(of: editor.entry.id) }
        } label: {
          HStack(spacing: 8) {
            IconView(.edit, size: 20)
            Text("عدّل")
          }
        }
        .buttonStyle(QuietButton()).disabled(editor.isWorking)
        .help(editor.entry.reel.isCarousel ? "غيّر الصور أو ترتيبها أو الكلام" : "غيّر الفيديو أو الكلام")
      }
      if editor.entry.isOut {
        Button {
          isRemoving = true
        } label: {
          HStack(spacing: 8) {
            IconView(.trash, size: 20)
            Text("امسح الريل")
          }
        }
        .buttonStyle(QuietButton()).disabled(editor.isWorking)
      }
      if !editor.isLocked || editor.canUnlock {
        Button {
          isDeleting = true
        } label: {
          IconView(.trash, size: 20)
        }
        .buttonStyle(QuietButton())
        .help("امسح الريل").accessibilityLabel("امسح الريل")
      }
    }
    .padding(.horizontal, 4)
  }

  private var platforms: String { editor.draft.platforms.names }

  private var subtitle: String {
    let length = editor.video.map { "فيديو \($0.length)" }
    return [length, platforms.isEmpty ? nil : "ل\(platforms)"].compactMap(\.self).joined(separator: "، ")
  }

  private var barText: String {
    guard let time = editor.draft.scheduledAt else { return "لسه ما اخترتش الميعاد." }
    let text = ArabicDate.text(time, now: model.now)
    if editor.canUnlock { return "متوافق عليه لميعاد \(text). لو عدّلت هتحتاج توافق تاني." }
    if editor.isLocked { return editor.entry.posts.contains { $0.status == .scheduled } ? "نزل على منصة، والباقي ميعاده \(text)." : "الميعاد كان \(text)." }
    return "الميعاد: \(text)\(platforms.isEmpty ? "" : "، على \(platforms)")."
  }

  private func act(_ action: @escaping () async -> Void) {
    Task {
      await action()
      await model.load()
      model.handOver()
    }
  }
}

/// The cover, until the user plays the video.
struct ReelPlayer: View {
  let video: URL?
  let picture: URL?
  @State var player: AVPlayer?

  var body: some View {
    Group {
      if let player {
        PlayerView(player: player).clipShape(.rect(cornerRadius: 22))
      } else {
        Button {
          guard let video else { return }
          let player = AVPlayer(url: video)
          self.player = player
          player.play()
        } label: {
          CoverTile(picture: picture, icon: 52, radius: 22)
            .overlay { if picture != nil { PlayMark() } }
            .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.bare(22))
        .accessibilityLabel("شغّل الفيديو")
      }
    }
    .frame(width: 281, height: 500)
    .onDisappear { player?.pause() }
    .onChange(of: picture) { player = nil }  // a new cover should be seen
  }
}

/// AppKit's player: SwiftUI's VideoPlayer ends the app when it appears in a package build.
private struct PlayerView: NSViewRepresentable {
  let player: AVPlayer

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .inline
    view.player = player
    return view
  }

  func updateNSView(_ view: AVPlayerView, context: Context) { view.player = player }
}

private struct PlayMark: View {
  var body: some View {
    IconView(.play, size: 52).foregroundStyle(.white).padding(8).background(.black.opacity(0.35), in: .circle)
  }
}
