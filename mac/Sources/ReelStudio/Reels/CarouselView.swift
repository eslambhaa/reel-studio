import ImageIO
import Observation
import ReelStudioCore
import SwiftUI
import UniformTypeIdentifiers

/// Pictures that go out as one post.
@MainActor @Observable
final class CarouselForm {
  private(set) var images: [URL] = []
  var draft = ReelDraft(reel: Reel(title: "", videoPath: ""), platforms: [.instagram])
  var linkText = ""
  private(set) var failure: String?
  private(set) var isSaving = false
  /// The pictures of the carousel it was opened from again, where the app keeps them.
  @ObservationIgnored private let opened: [URL: String]
  var isOpened: Bool { !opened.isEmpty }

  init() { opened = [:] }

  /// One that is saved and was never approved.
  init(opening entry: ReelEntry, files: [URL]) {
    (draft, images) = (entry.draft, files)
    opened = Dictionary(zip(files, entry.reel.slides)) { first, _ in first }
    linkText = entry.reel.replyLink?.absoluteString ?? ""
  }

  var isUntouched: Bool { images.isEmpty && draft.reel.caption.isEmpty && linkText.isEmpty && draft.scheduledAt == nil }
  var canSave: Bool { Reel.slideCount.contains(images.count) && !isSaving }

  /// In the order they were chosen in, and no picture twice.
  func add(_ files: [URL]) {
    failure = nil
    for file in files where !images.contains(file) {
      guard images.count < Reel.slideCount.upperBound else {
        failure = "إنستجرام بياخد لحد \(Reel.slideCount.upperBound) صور في الكاروسيل."
        return
      }
      images.append(file)
    }
  }

  func remove(_ file: URL) { images.removeAll { $0 == file } }

  func move(_ file: URL, by step: Int) {
    guard let from = images.firstIndex(of: file), images.indices.contains(from + step) else { return }
    images.swapAt(from, from + step)
  }

  /// All or nothing, as with a video.
  func save(in library: Library, at now: Date) async -> UUID? {
    guard canSave else { return nil }
    let link = ReplyLink.parse(linkText)
    guard link != nil || linkText.allSatisfy(\.isWhitespace) else {
      failure = Failure.badLink
      return nil
    }
    (isSaving, failure) = (true, nil)
    defer { isSaving = false }
    let id = draft.reel.id
    var (number, isStored) = (0, false)
    do {
      var reel = draft.reel
      if reel.title.allSatisfy(\.isWhitespace) { reel.title = "كاروسيل \(ArabicDate.day(now))" }
      let keyword = reel.replyKeyword?.trimmingCharacters(in: .whitespacesAndNewlines)
      (reel.replyKeyword, reel.replyLink) = (keyword?.isEmpty == false ? keyword : nil, link)
      reel.slides = []
      for image in images {
        number += 1
        let path = if let path = opened[image] { path } else { try await library.media.addSlide(image, to: id) }
        reel.slides.append(path)
      }
      let entry = try await library.store.save(ReelDraft(reel: reel, platforms: [.instagram], scheduledAt: draft.scheduledAt), at: now)
      isStored = true
      library.media.keep(id)
      for post in entry.posts { _ = try? await library.store.apply(.submit, to: post.id, at: now) }  // a draft can still be approved
      return id
    } catch {
      if !isStored && !isOpened { library.media.undoAdding(id) }
      failure = (error is MediaError ? "الصورة رقم \(number): " : "") + Failure.text(error)
      return nil
    }
  }
}

struct CarouselView: View {
  let model: AppModel
  @Bindable var form: CarouselForm

  var body: some View {
    StepPage(model: model) {
      PageHeader("كاروسيل صور", "من صورتين لـ 10، بينزلوا مع بعض على إنستجرام.")
      if let failure = form.failure { WarningRow(text: failure, isBad: true) }
      Card("الصور", .image) {
        if form.images.isEmpty { Note("إنستجرام بيقص كل الصور على مقاس أول صورة، فخلّيهم مقاس واحد. الأحسن 4:5 بالطول.") }
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 12) {
            ForEach(Array(form.images.enumerated()), id: \.element) { index, file in tile(file, index) }
            Button {
              Task { form.add(await FilePanel.pick([.image])) }
            } label: {
              VStack(spacing: 8) {
                IconView(.add)
                Text(form.images.isEmpty ? "اختار الصور" : "ضيف صور").font(.plex(15))
              }
              .foregroundStyle(.token(.fg)).frame(width: 160, height: 200)
              .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.token(.muted), style: StrokeStyle(lineWidth: 2, dash: [7, 5])) }
              .contentShape(.rect)
            }
            .buttonStyle(.bare(14)).disabled(form.images.count >= Reel.slideCount.upperBound)
          }
          .padding(4)
        }
      }
      HStack(alignment: .top, spacing: 16) {
        Card("الكلام", .edit) {
          LabeledField(title: "عنوان ليك انت", text: $form.draft.reel.title, prompt: "مش بيظهر للناس")
          LabeledField(title: "الكابشن", text: $form.draft.reel.caption, prompt: "اكتب الكلام اللي هينزل مع الصور", lines: 5)
        }
        VStack(spacing: 16) {
          Card("الميعاد", .calendar) {
            TimeField(date: $form.draft.scheduledAt, now: model.now, best: model.bestTime.next(after: model.now))
          }
          Card("الرد على الكومنتات", .reply) {
            LabeledField(title: "الكلمة اللي هيكتبوها", text: $form.draft.reel.replyKeyword.orEmpty, prompt: "اختياري")
            LabeledField(title: "رابط الملف", text: $form.linkText, prompt: "اختياري", isLatin: true)
            SwitchRow(title: "الملف للمتابعين بس", detail: "اللي مش متابع هيتطلب منه يتابع الأول", isOn: $form.draft.reel.followersOnly)
          }
        }
      }
    } bar: {
      if form.isSaving { ProgressView().controlSize(.small) }
      Text(form.images.count < Reel.slideCount.lowerBound ? "اختار صورتين على الأقل." : "\(form.images.count) صور. هتراجعه قبل ما ينزل.")
      Spacer()
      Button("كمّل للمراجعة") { Task { await model.saveCarousel() } }.buttonStyle(PrimaryButton()).disabled(!form.canSave)
    }
    .disabled(form.isSaving)
  }

  private func tile(_ file: URL, _ index: Int) -> some View {
    VStack(spacing: 4) {
      CoverTile(picture: file, icon: 30, radius: 14).frame(width: 160, height: 200)
        .overlay(alignment: .topLeading) {
          Text("\(index + 1)").font(.plex(13, .semibold)).foregroundStyle(.white).frame(width: 26, height: 26)
            .background(.black.opacity(0.6), in: .circle).padding(8)
        }
      HStack(spacing: 0) {
        button(.previous, "قدّمها", index) { form.move(file, by: -1) }.disabled(index == 0)
        button(.trash, "شيلها", index) { form.remove(file) }
        button(.next, "أخّرها", index) { form.move(file, by: 1) }.disabled(index == form.images.count - 1)
      }
    }
  }

  private func button(_ icon: Icon, _ name: String, _ index: Int, action: @escaping () -> Void) -> some View {
    Button(action: action) { IconView(icon, size: 18).frame(width: 44, height: 40).contentShape(.rect) }
      .buttonStyle(.bare(12)).help(name).accessibilityLabel("\(name): صورة \(index + 1)")
  }
}

/// A saved carousel, one picture at a time.
struct Slides: View {
  let files: [URL?]
  @State private var index = 0

  var body: some View {
    VStack(spacing: 8) {
      CoverTile(picture: files.indices.contains(index) ? files[index] : nil, icon: 40, radius: 22).frame(width: 281, height: 351).id(index)
      HStack {
        Button { index -= 1 } label: { IconView(.previous, size: 20).frame(width: 44, height: 44).contentShape(.rect) }
          .buttonStyle(.bare(12)).disabled(index == 0).accessibilityLabel("الصورة اللي قبلها")
        Text("\(index + 1) من \(files.count)").font(.plex(13)).foregroundStyle(.token(.muted))
        Button { index += 1 } label: { IconView(.next, size: 20).frame(width: 44, height: 44).contentShape(.rect) }
          .buttonStyle(.bare(12)).disabled(index >= files.count - 1).accessibilityLabel("الصورة اللي بعدها")
      }
    }
  }
}
