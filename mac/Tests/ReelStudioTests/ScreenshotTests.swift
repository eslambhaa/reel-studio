import AppKit
import Foundation
import ReelStudioCore
import SwiftUI
import Testing

@testable import ReelStudio

#if DEBUG  // Demo is not in release builds
  /// Draws the real screens to PNG files for comparing with Figma:
  ///   REELSTUDIO_SHOTS=/some/folder swift test --filter Screenshot
  @MainActor @Suite(.serialized) struct ScreenshotTests {
    nonisolated static let folder = ProcessInfo.processInfo.environment["REELSTUDIO_SHOTS"].map { URL(filePath: $0) }

    /// name, theme, size. A name starts with its screen.
    nonisolated static let shots: [(String, AppTheme, CGSize)] =
      AppTheme.allCases.map { ("home-\($0.rawValue)", $0, CGSize(width: 1280, height: 820)) }
      + ["reels", "settings", "empty", "error", "new", "new-filled", "review", "approved", "missed", "replies", "replies-working", "stats", "setup"].map {
        ($0, .paper, CGSize(width: 1280, height: 820))
      }
      + [
        ("home-small", .paper, CGSize(width: 1000, height: 680)),
        ("settings-small", .mint, CGSize(width: 1000, height: 680)),
        ("settings-whole", .paper, CGSize(width: 1280, height: 2000)),
        ("stats-whole", .paper, CGSize(width: 1280, height: 2300)),
        ("ideas", .paper, CGSize(width: 1280, height: 820)),
        ("profile", .paper, CGSize(width: 1280, height: 820)),
        ("carousel", .paper, CGSize(width: 1280, height: 1000)),
        ("batch", .paper, CGSize(width: 1280, height: 1000)),
        ("replies-whole", .paper, CGSize(width: 1280, height: 1700)),
        ("accounts", .paper, CGSize(width: 1280, height: 1000)),
        ("accounts-working", .paper, CGSize(width: 1280, height: 1000)),
        ("licence", .paper, CGSize(width: 1280, height: 820)),
        ("youtube", .paper, CGSize(width: 1100, height: 760)),
        ("replies-news", .paper, CGSize(width: 1280, height: 820)),
        ("reply", .paper, CGSize(width: 1280, height: 900)),
        ("reply-new", .grey, CGSize(width: 1280, height: 900)),
        ("site-link", .paper, CGSize(width: 1280, height: 900)),
        ("site-file", .paper, CGSize(width: 1280, height: 1000)),
        ("site-settings", .paper, CGSize(width: 1280, height: 2200)),
        ("title", .paper, CGSize(width: 520, height: 300)),
        ("approve", .paper, CGSize(width: 620, height: 560)),
        ("delete", .paper, CGSize(width: 540, height: 460)),
      ]

    private static let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.screens")

    /// Installed, connected, and with people in the log.
    private static var working: Replies {
      let time = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
      let rows = ["sent", "file_sent", "asked_to_follow", "failed"].enumerated().map {
        #"{"id": \#($0 + 1), "reel": "\#(UUID())", "username": "sample.fan\#($0)", "text": "عايز إضاءة", "result": "\#($1)", "at": "\#(time)"}"#
      }.joined(separator: ",")
      let fake = FakeHTTP { call, _ in
        switch call.name {
        case "GET /status":
          .json(#"{"version": 1, "connected": true, "username": "sample.account", "lastCheck": "\#(time)", "lastEvent": "\#(time)", "reels": 4}"#)
        case "GET /log?after=0": .json(#"{"rows": [\#(rows)]}"#)
        case let name where name.hasPrefix("GET /log"): .json(#"{"rows": []}"#)
        case "GET /client/v4/accounts?per_page=5": .json(#"{"result": [{"id": "a"}]}"#)
        case let name where name.contains("d1/database"): .json(#"{"result": [{"uuid": "d", "name": "reel-studio"}]}"#)
        case let name where name.contains("kv/namespaces"): .json(#"{"result": [{"id": "k", "title": "reel-studio"}]}"#)
        case let name where name.hasSuffix("workers/subdomain") && name.hasPrefix("GET"):
          .json(#"{"result": {"subdomain": "sample"}}"#)
        default: .json(#"{"ok": true, "bad": [], "result": {}}"#)
        }
      }
      return Replies(secrets: secrets, http: fake.http, script: { Data() }, pause: {})
    }

    @Test(.enabled(if: folder != nil), arguments: shots, [false, true])
    func draw(shot: (String, AppTheme, CGSize), dark: Bool) async throws {
      let (name, theme, size) = shot
      Theme.registerFonts(in: fontsDirectory)
      let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
      defer { try? FileManager.default.removeItem(at: directory) }
      let licensing = name == "licence" ? Licensing(publicKey: Data(count: 32).base64EncodedString(), secrets: Self.secrets) : nil
      let siteSuite = "reelstudio-\(UUID())"
      defer { UserDefaults.discard(siteSuite) }
      let siteDefaults = UserDefaults(suiteName: siteSuite)!
      siteDefaults.set("files.example.com", forKey: Site.addressKey)
      let site = name.hasPrefix("site") ? Site(defaults: siteDefaults, secrets: Self.secrets) : nil
      let model = AppModel(replies: name.hasSuffix("-working") ? Self.working : Replies(secrets: Self.secrets), licensing: licensing, site: site) {
        if name == "error" { throw DatabaseError.damaged }
        return try Library(directory: directory)
      }
      if !["empty", "error"].contains(name) { try await Demo.fill(Library(directory: directory)) }
      await model.load()
      switch name {
      case "new", "new-filled":
        await model.show(.newReel)
        if name == "new-filled", let library = model.library {
          let file = directory.appending(path: "أول ريل.mp4")
          try await SampleVideo.make(at: file, seconds: 95, width: 540, height: 960)
          await model.newReel.choose(file, in: library.media)
          model.newReel.draft.reel.replyKeyword = "دليل"
        model.newReel.draft.platforms = Set(Platform.allCases)
          model.newReel.linkText = "drive.google.com/file/d/1"
          model.newReel.draft.scheduledAt = .now.addingTimeInterval(86400)
        }
      case "site-link", "site-file":
        await model.show(.newReel)
        if name == "site-file" {
          let file = directory.appending(path: "wan-guide.pdf")
          try (Data("%PDF-".utf8) + Data(count: 1_900_000)).write(to: file)
          await model.newReel.choose(pdf: file)
          model.newReel.file?.file.title = "دليل Wan المجاني خطوة بخطوة"
          model.newReel.draft.reel.replyKeyword = "wan"
        }
      case "site-settings": await model.show(.settings)
      case "review", "approved", "missed":
        let status: PostStatus = name == "review" ? .awaitingApproval : name == "approved" ? .scheduled : .missed
        await model.show(.reel(try #require(model.entries.first { $0.status == status }).id))
      case "replies-working", "accounts-working":
        let store = try #require(model.library?.store)
        try await model.replies.install(key: "k", in: store)
        await model.show(name == "replies-working" ? .replies : .accounts)
      case "replies", "replies-whole": await model.show(.replies)
      case "reply", "reply-new":
        await model.show(.replies)
        await model.replies.refresh(in: try #require(model.library?.store))
        model.replies.form = name == "reply" ? RuleForm(try #require(model.replies.rules.first)) : RuleForm(forNewest: true)
      case "replies-news":
        await model.show(.replies)
        model.replies.typedAuto = "نورت"
        model.news = News(isBad: false, title: "تعديلك شغال من دلوقتي", detail: "أي رسالة جديدة هتطلع بيه. \(News.replies(2))")
      case "carousel": await model.show(.carousel)
      case "ideas", "profile":
        let store = try #require(model.library?.store)
        for (title, day) in [("3 أخطاء في الإضاءة، الجزء التاني", 1), ("إزاي أختار الغلاف", 3), ("جولة في الاستوديو", nil)] as [(String, Int?)] {
          try await store.save(Idea(title: title, day: day.map { Idea.name(of: .now.addingTimeInterval(Double($0) * 86400)) }))
        }
        await model.load()
        model.reelsWay = name == "ideas" ? .ideas : .profile
        await model.show(.reels)
      case "batch":
        if let library = model.library {
          var files: [URL] = []
          for number in 1...3 {
            let file = directory.appending(path: "ريل \(number).mp4")
            try await SampleVideo.make(at: file, seconds: 5, width: 540, height: 960)
            files.append(file)
          }
          await model.batch.add(files, in: library.media)
          model.batch.start = .now.addingTimeInterval(86400)
          #expect(model.batch.items.count == 3 && model.batch.dates.count == 3)
        }
        await model.show(.batch)
      case "setup":
        await model.noteSetup()
        await model.confirmAccount()
        await model.show(.setup)
      case "stats", "stats-whole":
        let store = try #require(model.library?.store)
        try await store.absorb(Demo.numbers(now: .now))
        try await store.add(Demo.replies(now: .now))
        await model.loadNumbers()
        await model.show(.stats)
      default:
        await model.show(name.hasPrefix("reels") ? .reels : name.hasPrefix("settings") ? .settings : name.hasPrefix("accounts") ? .accounts : .home)
      }
      let suite = "reelstudio-\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { UserDefaults.discard(suite) }
      defaults.set(theme.rawValue, forKey: "theme")

      let root =
        if name == "youtube", let store = model.library?.store {
          AnyView(Card("الحسابات", .folder) { YouTubeForm(model: model, store: store) }.padding(16).background(.token(.ground)).environment(\.layoutDirection, .rightToLeft))
        } else if name == "title" {
          AnyView(TitleSheet(picture: nil, now: [Platform.instagram, .facebook, .youtube].names, title: "IMG_4821_final") { _ in })
        } else if name == "delete", let library = model.library, let out = model.entries.first(where: \.isOut) {
          AnyView(DeleteSheet(model: model, entry: out, library: library, forget: { true }, close: {}))
        } else if name == "approve" {
          AnyView(ApproveSheet(model: model, entries: Array(model.entries.prefix(3))) { _ in })
        } else { AnyView(RootView(model: model)) }
      let view = NSHostingView(rootView: root.defaultAppStorage(defaults))
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height), styleMask: [.borderless],
        backing: .buffered,
        defer: false)
      window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      window.contentView = view
      view.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(900))
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: Self.folder!.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
    }
  }
#endif
