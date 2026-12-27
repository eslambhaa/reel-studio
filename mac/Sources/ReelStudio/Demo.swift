#if DEBUG
  import Foundation
  import ReelStudioCore

  /// Sample reels in a temporary folder. Debug builds only.
  enum Demo {
    static let directory = FileManager.default.temporaryDirectory.appending(path: "ReelStudioDemo-\(UUID())")

    /// Two months of made-up numbers.
    static func numbers(now: Date) -> AccountNumbers {
      let format = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
      func day(_ ago: Int) -> String { now.addingTimeInterval(-Double(ago) * 86400).formatted(format) }
      let posts = [("الإضاءة في 3 خطوات", 58), ("خطة أسبوع كامل", 21), ("غلاف يشد العين", 6)]
      var (all, totals) = (AccountNumbers(), [0, 0, 0])
      all.media = posts.enumerated().map {
        .init(id: "\($0 + 1)", platform: .instagram, caption: $1.0, permalink: "https://example.com/\($0)", at: "\(day($1.1))T10:00:00.000Z")
      }
      for ago in (0...61).reversed() {
        all.days.append(.init(day: day(ago), followers: 4200 + (61 - ago) * 9 + ago % 4 * 5))
        for (index, post) in posts.enumerated() where ago <= post.1 {
          let age = post.1 - ago
          totals[index] += 2600 / (age / 3 + 1) + (ago * 37 + index * 91) % 160
          all.numbers.append(.init(day: day(ago), media: "\(index + 1)", views: totals[index], comments: totals[index] / 90))
        }
      }
      return all
    }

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
