#if DEBUG
  import Foundation
  import ReelStudioCore

  /// Sample reels from the Figma file, in a temporary folder. Debug builds only.
  enum Demo {
    static let directory = FileManager.default.temporaryDirectory.appending(path: "ReelStudioDemo-\(UUID())")

    static func fill(_ store: ReelStore, now: Date = .now) async throws {
      func add(_ title: String, _ keyword: String?, _ hours: Double, _ events: [PostEvent], _ platforms: [Platform])
        async throws
      {
        let reel = Reel(
          title: title, videoPath: "/demo.mp4", replyKeyword: keyword, createdAt: now.addingTimeInterval(-hours * 60))
        try await store.save(reel)
        for platform in platforms {
          var post = Post(reelID: reel.id, platform: platform, scheduledAt: now.addingTimeInterval(hours * 3600))
          for event in events { try post.apply(event, at: min(now, post.scheduledAt ?? now)) }
          try await store.save(post)
        }
      }
      try await add("3 أخطاء في الإضاءة", "إضاءة", 3, [.submit], [.instagram, .facebook])
      try await add("إزاي تصور من غير كاميرا", "موبايل", 25, [.submit, .approve], [.instagram, .facebook])
      try await add(
        "خطة محتوى لأسبوع كامل من غير ما تتعب ولا تضيع يومك في التفكير (Weekly Plan)", "خطة", 50, [.submit, .approve],
        [.instagram])
      try await add("أول 3 ثواني في الريل", nil, -5, [.submit, .approve, .expire], [.instagram])
      try await add("غلاف يشد العين", "غلاف", -20, [.submit, .approve, .start, .succeed], [.instagram, .facebook])
    }
  }
#endif
