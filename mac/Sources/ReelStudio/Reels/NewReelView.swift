import ReelStudioCore
import SwiftUI
import UniformTypeIdentifiers

/// A video dragged from Finder or Photos. It is copied while the drop is still open: Photos deletes its file after.
struct DroppedVideo: Transferable {
  /// The failure travels too: thrown inside the drop, nobody would see it.
  let file: Result<URL, any Error>

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .movie) { received in
      DroppedVideo(file: Result { try MediaStore(directory: AppModel.dataDirectory()).stage(received.file) })
    }
  }
}

struct NewReelView: View {
  let model: AppModel
  @Bindable var new: NewReel
  let media: MediaStore

  var body: some View {
    StepPage(model: model) {
      PageHeader("ريل جديد", "الفيديو والرد بتاعه في خطوة واحدة.")
      if let failure = new.failure { WarningRow(text: failure, isBad: true) }
      HStack(alignment: .top, spacing: 16) {
        VideoWell(new: new, media: media).frame(width: 300)
        VStack(spacing: 16) {
          Card("الرد على الكومنتات", .reply) {
            LabeledField(
              title: "الكلمة اللي هيكتبوها", text: $new.draft.reel.replyKeyword.orEmpty, prompt: "مثلًا: إضاءة")
            if let site = model.site {
              SiteFileField(new: new, site: site)
                .onChange(of: new.draft.reel.replyKeyword) { new.draft.keywordChanged(from: $0, to: $1) }
            } else {
              LabeledField(
                title: "رابط الملف اللي هيوصلهم", text: $new.linkText, prompt: "الصق الرابط من Google Drive",
                isLatin: true)
              Text("لو مش عايز رد تلقائي، سيب الخانتين فاضيين.").font(.plex(13)).foregroundStyle(.token(.muted))
            }
            SwitchRow(
              title: "الملف للمتابعين بس", detail: "اللي مش متابع هيتطلب منه يتابع الأول",
              isOn: $new.draft.reel.followersOnly)
            AnswersRow(answers: $new.draft.reel.answers, keyword: new.draft.reel.replyKeyword ?? "")
          }
          Card("ينزل فين وإمتى", .calendar) {
            TimeField(date: $new.draft.scheduledAt, now: model.now, best: model.bestTime.next(after: model.now))
            PlatformRows(draft: $new.draft, hasYouTube: model.publisher.channel != nil)
            PublishExtras(draft: $new.draft)
          }
        }
      }
    } bar: {
      if new.isSaving {
        ProgressView().controlSize(.small)
        Text(new.isUploading ? "بنرفع الملف على موقعك..." : "بننسخ الفيديو...")
      } else if new.isChoosing {
        ProgressView().controlSize(.small)
        Text("بنقرا الفيديو...")
      } else {
        Text(new.video == nil ? "اختار فيديو الأول عشان تكمل." : "احفظه مسودة، أو كمّل للمراجعة.")
      }
      Spacer()
      Button("احفظ مسودة") { Task { await model.saveNewReel(thenReview: false) } }.buttonStyle(QuietButton())
        .disabled(new.video == nil || new.isChoosing)
      Button("كمّل للمراجعة") { Task { await model.saveNewReel(thenReview: true) } }.buttonStyle(PrimaryButton())
        .disabled(new.video == nil || new.isChoosing)
    }
    .disabled(new.isSaving)
  }
}

struct PlatformRows: View {
  @Binding var draft: ReelDraft
  let hasYouTube: Bool

  var body: some View {
    let offered = Platform.offered(youTube: hasYouTube || draft.platforms.contains(.youtube))
    ForEach(offered, id: \.self) { platform in
      SwitchRow(title: platform.title, detail: platform.limit, isOn: $draft.platform(platform))
      if platform != offered.last { Rectangle().fill(.token(.border)).frame(height: 1) }
    }
    // It often starts as the name of the file, and only YouTube shows it to people.
    if draft.platforms.contains(.youtube), !draft.reel.title.isEmpty {
      Note("يوتيوب هيعرض العنوان ده للناس: «\(draft.reel.title)».")
    }
  }
}

private struct VideoWell: View {
  let new: NewReel
  let media: MediaStore
  @State private var isChoosing = false
  @State private var isTargeted = false
  @State private var preview: CGImage?

  var body: some View {
    VStack(spacing: 10) {
      if let info = new.info {
        ZStack {
          RoundedRectangle(cornerRadius: 20).fill(.token(.fill))
          if let preview {
            Image(decorative: preview, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 20))
          }
        }
        .frame(height: 380)
        Text(new.draft.reel.title).font(.plex(15, .semibold)).lineLimit(2).multilineTextAlignment(.center)
        Text(info.length).font(.plex(13)).foregroundStyle(.token(.muted))
        if let found = new.found { Text(found).font(.plex(13)).foregroundStyle(.token(.muted)) }
        ForEach(videoProblems(info), id: \.self) { WarningRow(text: $0.text) }
      } else {
        IconView(.upload, size: 40)
        Text("اسحب الفيديو هنا").font(.plex(18, .semibold))
        Text("فيديو بالطول، زي اللي بتنزله من الموبايل").font(.plex(13)).foregroundStyle(.token(.muted))
      }
      Button(new.video == nil ? "اختار فيديو" : "غيّر الفيديو") { isChoosing = true }.buttonStyle(QuietButton())
    }
    .foregroundStyle(.token(.fg))
    .multilineTextAlignment(.center)
    .padding(16)
    .frame(maxWidth: .infinity, minHeight: 440)
    .background(.token(isTargeted ? .fill : .rail), in: .rect(cornerRadius: 22))
    .overlay {
      RoundedRectangle(cornerRadius: 22)
        .strokeBorder(.token(isTargeted ? .fg : .muted), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
    }
    .dropDestination(for: DroppedVideo.self) { videos, _ in
      guard let video = videos.first else { return false }
      for case .success(let extra) in videos.dropFirst().map(\.file) { media.unstage(extra) }
      switch video.file {
      case .success(let file): Task { await new.choose(file, in: media) }
      case .failure(let error): new.fail(error)
      }
      return true
    } isTargeted: {
      isTargeted = $0
    }
    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.movie]) { result in
      Task {
        switch result {
        case .success(let file): await new.choose(file, in: media)
        case .failure(let error): new.fail(error)
        }
      }
    }
    .task(id: new.video) {
      preview = nil
      if let video = new.video { preview = await MediaStore.preview(of: video) }
    }
  }

  private func videoProblems(_ info: VideoInfo) -> [ReelProblem] {
    new.draft.problems(video: info, now: .now).filter { problem in
      switch problem {
      case .tooShort, .tooLong, .notVertical, .tooWide, .tooLarge, .badFormat, .hiddenCut, .badFacebookShape: true
      default: false
      }
    }
  }
}
