import Foundation
import ReelStudioCore
import Testing
import os

@testable import ReelStudio

/// Two uploads at once would fill the customer's line.
@MainActor @Suite struct UploadTurnTests {
  private struct Line {
    var now = 0
    var most = 0
    var order: [String] = []
    var isHeld = false
  }

  /// One reel to Instagram and one to YouTube.
  private func withBoth(
    instagram: TimeInterval, youTube: TimeInterval, _ body: (Publisher, Library, [ReelEntry], OSAllocatedUnfairLock<Line>) async throws -> Void
  ) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    defer {
      try? FileManager.default.removeItem(at: directory)
      for name in SecretName.allCases { try? secrets.remove(name) }
    }
    let library = try Library(directory: directory)
    let size = YouTube.piece * 2 + 100
    let (service, channel) = (FakeService(), FakeYouTube(size: size))
    let fake = FakeHTTP { call, _ in call.host.contains("googleapis") ? channel.answer(call) : service.answer(call) }
    let line = OSAllocatedUnfairLock(initialState: Line())
    let http: HTTP = { [http = fake.http] request in
      let isGoogle = request.url!.host()!.contains("googleapis")
      let isPiece = request.httpMethod == "PUT"
        && (isGoogle ? request.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes */") == false : request.url!.path().hasPrefix("/files/"))
      guard isPiece else { return try await http(request) }
      line.withLock { $0.now += 1; $0.most = max($0.most, $0.now); $0.order.append(isGoogle ? "Y" : "S") }
      defer { line.withLock { $0.now -= 1 } }
      repeat { try await Task.sleep(for: .milliseconds(10)) } while line.withLock(\.isHeld)
      return try await http(request)
    }
    let replies = Replies(secrets: secrets, http: http, script: { Data("s".utf8) }, pause: {})
    try await replies.install(key: "k", in: library.store)
    let keys = YouTubeKeys(clientID: "c", clientSecret: "s", refreshToken: "A", channel: "قناة", channelID: "A")
    try secrets.set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .youtube)
    var entries: [ReelEntry] = []
    for (platform, due) in [(Platform.instagram, instagram), (.youtube, youTube)] {
      let id = UUID()
      let folder = directory.appending(path: "media/\(id)")
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data(count: size).write(to: folder.appending(path: "video.mp4"))
      let reel = Reel(id: id, title: "ريل", videoPath: "media/\(id)/video.mp4", caption: "ك")
      let draft = try await library.store.save(ReelDraft(reel: reel, platforms: [platform], scheduledAt: .now.addingTimeInterval(due)), at: .now)
      entries.append(try await library.store.approve(draft, at: .now))
    }
    try await body(Publisher(replies: replies, secrets: secrets, http: http), library, entries, line)
  }

  /// `first` sends all that is left of it once it starts.
  private func isWhole(_ lane: String, in order: [String]) -> Bool {
    guard let start = order.firstIndex(of: lane), let end = order.lastIndex(of: lane) else { return false }
    return order[start...end].allSatisfy { $0 == lane }
  }

  @Test(arguments: [(3600.0, 7200.0, "S"), (7200, 3600, "Y")])
  func oneAtATimeAndTheSoonestFirst(instagram: Double, youTube: Double, first: String) async throws {
    try await withBoth(instagram: instagram, youTube: youTube) { publisher, library, _, line in
      await publisher.step(in: library)
      let seen = line.withLock(\.self)
      #expect(seen.most == 1)
      #expect(isWhole(first, in: seen.order), "\(seen.order)")
      let posts = try await library.store.posts()
      #expect(posts.allSatisfy { $0.delivery.deliveredAt != nil })
      #expect(publisher.steps.isEmpty && publisher.youTubeSteps.isEmpty)
    }
  }

  @Test func theOneThatWaitsSaysSoAndCanBeTakenBack() async throws {
    try await withBoth(instagram: 3600, youTube: 7200) { publisher, library, entries, line in
      line.withLock { $0.isHeld = true }
      let step = Task { await publisher.step(in: library) }
      while publisher.steps[entries[0].id] != .waiting && publisher.youTubeSteps[entries[1].id] != .waiting { try await Task.sleep(for: .milliseconds(5)) }
      if publisher.youTubeSteps[entries[1].id] == .waiting {
        try await publisher.recall(entries[1], in: library)
        #expect(publisher.youTubeSteps.isEmpty)
      }
      line.withLock { $0.isHeld = false }
      await step.value
      #expect(line.withLock(\.most) == 1)
      let sent = try await library.store.posts().first { $0.platform == .instagram }
      #expect(sent?.delivery.deliveredAt != nil)
    }
  }
}
