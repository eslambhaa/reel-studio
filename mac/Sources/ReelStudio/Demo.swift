#if DEBUG
  import Foundation
  import ReelStudioCore

  /// Sample reels in a temporary folder. Debug builds only.
  enum Demo {
    static let directory = FileManager.default.temporaryDirectory.appending(path: "ReelStudioDemo-\(UUID())")
    /// Made once. The screenshots fill a new library 60 times, and making the videos each time took over 5 minutes.
    @MainActor private static var samples: [String: URL] = [:]

    /// Half a year of made-up numbers: a reel a week, each with a good start and a long tail.
    static func numbers(now: Date) -> AccountNumbers {
      let format = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
      func day(_ ago: Int) -> String { now.addingTimeInterval(-Double(ago) * 86400).formatted(format) }
      let titles = ["غلاف يشد العين", "أول 3 ثواني في الريل", "زاوية التصوير الصح", "خطة أسبوع كامل", "الإضاءة في 3 خطوات"]
      var all = AccountNumbers()
      var views: [Int: Int] = [:]
      for index in 0..<28 {
        let platform: Platform = index % 4 == 3 ? .facebook : .instagram
        all.media.append(
          AccountNumbers.Media(
            id: "\(index + 1)", platform: platform, caption: titles[index % 5], permalink: "https://example.com/\(index)",
            at: "\(day(index * 7 + 4))T10:00:00.000Z"))
      }
      for ago in (0...200).reversed() {
        let recent: Int = ago < 30 ? (30 - ago) * 2 : 0
        all.days.append(AccountNumbers.Day(day: day(ago), followers: 4200 + (200 - ago) * 5 + recent + ago % 5 * 4))
        for index in 0..<28 where ago <= index * 7 + 4 {
          let age: Int = index * 7 + 4 - ago
          let start: Int = 1500 - index * 32
          let gained: Int = start / (age / 2 + 1) + (ago * 37 + index * 91) % 70
          views[index, default: 0] += gained
          let sum: Int = views[index] ?? 0
          all.numbers.append(AccountNumbers.Line(day: day(ago), media: "\(index + 1)", views: sum, comments: sum / 60))
        }
      }
      return all
    }

    /// Made-up people who wrote the word.
    static func replies(now: Date) -> [ReplyLogEntry] {
      (0..<128).flatMap { person -> [ReplyLogEntry] in
        let at = now.addingTimeInterval(-86400 * Double(1 + person % 28))
        func entry(_ number: Int, _ result: ReplyResult) -> ReplyLogEntry {
          ReplyLogEntry(id: person * 2 + number, ruleID: UUID(uuidString: "3F2504E0-4F89-41D3-9A0C-0305E82C3301")!, username: "fan\(person)", comment: "غلاف", result: result, at: at)
        }
        return person < 7 ? [entry(1, .failed)] : person < 16 ? [entry(1, .sent)] : [entry(1, .sent), entry(2, .fileSent)]
      }
    }

    @MainActor static func fill(_ library: Library, now: Date = .now) async throws {
      func add(
        _ title: String, _ keyword: String?, _ hours: Double, _ events: [PostEvent], _ platforms: [Platform],
        color: (Double, Double, Double), seconds: Double = 42
      ) async throws {
        let id = UUID()
        let file = samples[title] ?? FileManager.default.temporaryDirectory.appending(path: "\(id).mp4")
        if samples[title] == nil {
          try await SampleVideo.make(
            at: file, seconds: seconds, width: 540, height: 960, red: color.0, green: color.1, blue: color.2)
          samples[title] = file
        }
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
