#if DEBUG
  import Foundation
  import ReelStudioCore

  /// Sample reels in a temporary folder. Debug builds only.
  enum Demo {
    static let directory = FileManager.default.temporaryDirectory.appending(path: "ReelStudioDemo-\(UUID())")

    static func fill(_ library: Library, now: Date = .now) async throws {
      func add(
        _ title: String, _ keyword: String?, _ hours: Double, _ events: [PostEvent], _ platforms: [Platform],
        color: (Double, Double, Double), seconds: Double = 42
      ) async throws {
        let id = UUID()
        let file = FileManager.default.temporaryDirectory.appending(path: "\(id).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        try await SampleVideo.make(
          at: file, seconds: seconds, width: 180, height: 320, red: color.0, green: color.1, blue: color.2)
        let reel = Reel(
          id: id, title: title, videoPath: try await library.media.addVideo(file, to: id),
          caption: keyword.map { "لو عايز الدليل كامل، اكتب «\($0)» في الكومنتات وهبعتهولك." } ?? "",
          replyKeyword: keyword, replyLink: keyword == nil ? nil : URL(string: "https://example.com/guide"),
          createdAt: now.addingTimeInterval(-hours * 60))
        let due = now.addingTimeInterval(hours * 3600)
        let entry = try await library.store.save(
          ReelDraft(reel: reel, platforms: Set(platforms), scheduledAt: due), at: now)
        for post in entry.posts {
          for event in events { try await library.store.apply(event, to: post.id, at: min(now, due)) }
        }
      }
      try await add(
        "3 أخطاء في الإضاءة", "إضاءة", 3, [.submit], [.instagram, .facebook], color: (0.71, 0.33, 0.16))
      try await add(
        "إزاي تصور من غير كاميرا", "موبايل", 25, [.submit, .approve], [.instagram, .facebook, .youtube, .tiktok],
        color: (0.17, 0.43, 0.56))
      try await add(
        "خطة محتوى لأسبوع كامل من غير ما تتعب ولا تضيع يومك في التفكير (Weekly Plan)", "خطة", 50, [.submit, .approve],
        [.instagram], color: (0.42, 0.30, 0.58), seconds: 95)
      try await add(
        "أول 3 ثواني في الريل", nil, -5, [.submit, .approve, .expire], [.instagram], color: (0.24, 0.49, 0.31))
      try await add(
        "غلاف يشد العين", "غلاف", -20, [.submit, .approve, .start, .succeed], [.instagram, .facebook],
        color: (0.55, 0.18, 0.36))
    }
  }
#endif
