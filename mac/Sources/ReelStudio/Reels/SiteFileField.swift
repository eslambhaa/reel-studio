import ReelStudioCore
import SwiftUI

/// The link that people get, or a PDF that goes up to the owner's page with the reel.
struct SiteFileField: View {
  @Bindable var new: NewReel
  let site: Site
  @State private var isTargeted = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("الملف اللي هيوصلهم").font(.plex(13)).foregroundStyle(.token(.muted))
      if let file = new.file { chosen(file) } else { link }
    }
    .contentShape(.rect)
    .dropDestination(for: URL.self) { files, _ in
      guard let file = files.first(where: \.isFileURL) else { return false }
      Task { await new.choose(pdf: file) }
      return true
    } isTargeted: { isTargeted = $0 }
    .focusMark(isTargeted, radius: 18)
    // A field with the cursor in it takes the drop itself, and writes where the file is.
    .onChange(of: new.linkText) { _, text in
      let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard path.lowercased().hasSuffix(".pdf"), let file = path.hasPrefix("/") ? URL(filePath: path) : URL(string: path), file.isFileURL else { return }
      new.linkText = site.link
      Task { await new.choose(pdf: file) }
    }
  }

  @ViewBuilder private var link: some View {
    HStack(spacing: 8) {
      LabeledField(title: "رابط الملف", text: $new.linkText, prompt: "الصق رابط، أو اسحب PDF هنا", isLatin: true, hidesTitle: true)
      Button("ارفع PDF", action: pick).buttonStyle(QuietButton())
    }
    if new.linkText == site.link {
      Text("ده لينك موقعك، بيتحط لوحده في كل ريل. غيّره، أو ارفع ملف الحلقة.").font(.plex(13)).foregroundStyle(.token(.muted))
    } else {
      HStack(spacing: 12) {
        if new.linkText.allSatisfy(\.isWhitespace) {
          Text("الريل ده من غير رد تلقائي.").font(.plex(13)).foregroundStyle(.token(.muted))
        }
        Button("رجّع لينك موقعي") { new.linkText = site.link }.buttonStyle(QuietButton())
      }
    }
  }

  private func chosen(_ file: PickedFile) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        IconView(.upload, size: 26)
        VStack(alignment: .leading, spacing: 0) {
          Text(file.name).font(.plex(15)).lineLimit(1).truncationMode(.middle)
          Text(file.size).font(.plex(13)).foregroundStyle(.token(.muted))
        }
        .accessibilityElement(children: .combine)
        Spacer()
        Button("غيّره", action: pick).buttonStyle(QuietButton())
        Button("شيله") { new.file = nil }.buttonStyle(QuietButton())
      }
      LabeledField(title: "اسمه على الموقع", text: typed(\.title, file), prompt: "مثلًا: دليل Wan المجاني")
      VStack(alignment: .leading, spacing: 4) {
        Text("القسم").font(.plex(13)).foregroundStyle(.token(.muted))
        Choices(options: SiteFile.Section.allCases, choice: typed(\.section, file), title: \.rawValue)
      }
      Text("هيظهر في صفحة موقعك لما الريل ينزل، مش قبله.").font(.plex(13)).foregroundStyle(.token(.muted))
    }
    .padding(16)
    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.token(.border)) }
  }

  private func typed<Value>(_ part: WritableKeyPath<SiteFile, Value>, _ file: PickedFile) -> Binding<Value> {
    Binding { (new.file ?? file).file[keyPath: part] } set: { new.file?.file[keyPath: part] = $0 }
  }

  private func pick() {
    Task { if let file = await FilePanel.pick([.pdf]).first { await new.choose(pdf: file) } }
  }
}

/// The key of the owner's page. Only the owner types it, and it stays in the Keychain.
struct SiteCard: View {
  let site: Site
  @State private var key = ""
  @State private var hasKey = false
  @State private var isWorking = false
  @State private var failure: String?

  var body: some View {
    Card("موقع ملفاتك", .link) {
      Text(hasKey ? "متوصل بـ \(site.page.host() ?? ""). ارفع ملف الحلقة من «ريل جديد»." : "الصق مفتاح \(site.page.host() ?? "") عشان ترفع ملفات الحلقات من التطبيق.")
        .font(.plex(13)).foregroundStyle(.token(.muted))
      if let failure { WarningRow(text: failure, isBad: true) }
      if hasKey {
        Button("افصل الموقع") { Task { await change { try site.disconnect() } } }.buttonStyle(QuietButton())
      } else {
        SecretField(title: "المفتاح", text: $key)
        Button(isWorking ? "بنجرّب المفتاح..." : "اربط الموقع") { Task { await change { try await site.connect(key); key = "" } } }
          .buttonStyle(QuietButton()).disabled(isWorking || key.allSatisfy(\.isWhitespace))
      }
    }
    .task { hasKey = site.hasKey }
  }

  private func change(_ work: () async throws -> Void) async {
    (isWorking, failure) = (true, nil)
    defer { isWorking = false }
    do { try await work() } catch SiteProblem.badKey {
      failure = "الموقع رفض المفتاح ده. انسخه تاني كله وجرّب."
    } catch is SiteProblem { failure = "الموقع ما ردّش. جرّب تاني بعد شوية." } catch {
      failure = "مش قادرين نوصل لمكان المفاتيح على الماك. جرّب تاني."
    }
    hasKey = site.hasKey
  }
}
