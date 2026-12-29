import Foundation
import ReelStudioCore
import Testing
import os

@testable import ReelStudio

/// YouTube, as far as an upload can tell. Only its own channel sees a private video, as with the real one.
final class FakeYouTube: Sendable {
  struct State {
    var arrived = 0
    var channel = "A"
    var owners: [String: String] = [:]
    var videos: [String: String] = [:]  // id: where it is
    var starts: [String] = []
    var losesLast = false
    var isOffline = false
    var isSignedOut = false
    var forgetsSession = false
    var cutAfter: Int?
    var keyEnds = false
    var takes: TimeInterval = 0
    var isHeld = false
  }
  let state = OSAllocatedUnfairLock(initialState: State())
  let size: Int
  init(size: Int) { self.size = size }

  func answer(_ call: FakeHTTP.Call) -> FakeHTTP.Answer {
    if call.method == "PUT", call.headers["Content-Range"]?.hasPrefix("bytes */") == false {
      // Not inside the lock: the test looks meanwhile.
      Thread.sleep(forTimeInterval: state.withLock(\.takes))
      while state.withLock(\.isHeld) { Thread.sleep(forTimeInterval: 0.01) }
    }
    return state.withLock { state in
      if state.isOffline { return .offline }
      if call.path == "/token" {
        state.channel = call.body.firstMatch(of: /refresh_token=(\w+)/).map { String($0.1) } ?? "A"
        return state.isSignedOut ? .json(#"{"error": "invalid_grant"}"#, 400) : .json(#"{"access_token": "A"}"#)
      }
      if call.method == "POST", call.path.contains("uploadType=resumable") {
        (state.arrived, state.forgetsSession) = (0, false)
        state.starts.append(call.body)
        return .answer("", 200, ["Location": "https://www.googleapis.com/upload/youtube/v3/videos?upload_id=\(state.starts.count)"])
      }
      if call.method == "PUT" {
        if state.forgetsSession { return .json("", 404) }
        let id = "V\(state.starts.count)"
        let range = call.headers["Content-Range"] ?? ""
        if let last = range.firstMatch(of: /-(\d+)\//).flatMap({ Int($0.1) }) {
          if let cut = state.cutAfter, last >= cut { return .offline }
          if state.keyEnds {
            state.keyEnds = false
            return .json("", 401)
          }
          state.arrived = last + 1
          if state.arrived >= size, state.videos[id] == nil {
            state.owners[id] = state.channel
            state.videos[id] = state.starts.last?.contains(#""public""#) == true ? "public" : "private"
            if state.losesLast { return .offline }
          }
        }
        if state.arrived >= size { return .json(#"{"id": "\#(id)"}"#, 201) }
        return .answer("", 308, state.arrived == 0 ? [:] : ["Range": "bytes=0-\(state.arrived - 1)"])
      }
      let id = call.path.firstMatch(of: /[?&]id=(\w+)/).map { String($0.1) } ?? ""
      let isSeen = state.videos[id] == "public" || state.owners[id] == state.channel
      if call.method == "DELETE" {
        guard isSeen else { return .json("", 404) }
        state.videos[id] = nil
        return .json("", 204)
      }
      guard isSeen, let place = state.videos[id] else { return .json(#"{"items": []}"#) }
      return .json(#"{"items": [{"status": {"uploadStatus": "processed", "privacyStatus": "\#(place)"}}]}"#)
    }
  }
}

@MainActor private struct Stage {
  let publisher: Publisher
  let library: Library
  let youTube: FakeYouTube
  let entries: [ReelEntry]
  let secrets: SecretStore
  var entry: ReelEntry { entries[0] }
  func post(_ number: Int = 0) async throws -> Post {
    try #require(try await library.store.posts().first { $0.reelID == entries[number].id })
  }
  func say(_ change: @Sendable (inout FakeYouTube.State) -> Void) { youTube.state.withLock { change(&$0) } }
  func connect(_ channel: String) throws {
    let keys = YouTubeKeys(clientID: "c", clientSecret: "s", refreshToken: channel, channel: "قناة \(channel)", channelID: channel)
    try secrets.set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .youtube)
  }
  func step(at now: Date = .now) async { await publisher.step(in: library, now: now) }
  var state: FakeYouTube.State { youTube.state.withLock(\.self) }
}

@MainActor private func withStage(
  due: Date = .now.addingTimeInterval(7200), pieces: Int = 2, reels: Int = 1, connected: Bool = true, _ body: (Stage) async throws -> Void
) async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
  let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
  defer {
    try? FileManager.default.removeItem(at: directory)
    for name in SecretName.allCases { try? secrets.remove(name) }
  }
  let library = try Library(directory: directory)
  let size = YouTube.piece * (pieces - 1) + 100
  let start = min(Date.now, due.addingTimeInterval(-60))
  var entries: [ReelEntry] = []
  for number in 0..<reels {
    let id = UUID()
    let folder = directory.appending(path: "media/\(id)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(count: size).write(to: folder.appending(path: "video.mp4"))
    let reel = Reel(id: id, title: "ريل", videoPath: "media/\(id)/video.mp4", caption: "ك")
    let time = due.addingTimeInterval(Double(number) * 86400)
    let draft = try await library.store.save(ReelDraft(reel: reel, platforms: [.youtube], scheduledAt: time), at: start)
    entries.append(try await library.store.approve(draft, at: start))
  }
  let youTube = FakeYouTube(size: size)
  let fake = FakeHTTP { call, _ in youTube.answer(call) }
  let replies = Replies(secrets: secrets, http: fake.http, script: { nil }, pause: {})
  let publisher = Publisher(replies: replies, secrets: secrets, http: fake.http)
  let stage = Stage(publisher: publisher, library: library, youTube: youTube, entries: entries, secrets: secrets)
  if connected { try stage.connect("A") }
  try await body(stage)
}

@MainActor @Suite struct YouTubeLaneTests {
  @Test func isThereBeforeItsTimeAndPublicAfter() async throws {
    try await withStage { stage in
      await stage.step()
      let sent = try await stage.post()
      #expect(sent.delivery.deliveredAt != nil && sent.status == .scheduled && stage.state.videos == ["V1": "private"])
      await stage.step()
      #expect(stage.state.starts.count == 1)
      stage.say { $0.videos["V1"] = "public" }
      await stage.step(at: .now.addingTimeInterval(7300))
      let out = try await stage.post()
      #expect(out.status == .published && out.delivery.url?.absoluteString == "https://www.youtube.com/shorts/V1")
    }
  }

  @Test func aPublicVideoIsDeletedOnlyFromItsOwnChannel() async throws {
    try await withStage { stage in
      await stage.step()
      stage.say { $0.videos["V1"] = "public" }
      await stage.step(at: .now.addingTimeInterval(7300))
      let out = try await stage.post()
      #expect(out.canBeRemoved)
      try stage.connect("B")
      await #expect(throws: YouTubeError.otherChannel("")) { try await stage.publisher.remove(out, in: stage.library) }
      try stage.connect("A")
      stage.say { $0.isOffline = true }
      await #expect(throws: YouTubeError.offline) { try await stage.publisher.remove(out, in: stage.library) }
      let still = try await stage.post()
      #expect(!still.isRemoved && stage.state.videos == ["V1": "public"])
      stage.say { $0.isOffline = false }
      try await stage.publisher.remove(out, in: stage.library)
      let gone = try await stage.post()
      #expect(gone.isRemoved && gone.badge.text == "اتمسح" && !gone.canBeRemoved && stage.state.videos.isEmpty)
      await #expect(throws: StoreError.changed) { try await stage.publisher.remove(gone, in: stage.library) }
    }
  }

  /// All of it arrived, and the answer did not.
  @Test func aLostAnswerIsNotASecondVideo() async throws {
    try await withStage { stage in
      stage.say { $0.losesLast = true }
      await stage.step()
      let before = try await stage.post()
      #expect(before.isHandedOver && before.delivery.deliveredAt == nil)
      stage.say { $0.losesLast = false }
      await stage.step()
      let after = try await stage.post()
      #expect(after.delivery.deliveredAt != nil && stage.state.starts.count == 1 && stage.state.videos.count == 1)
    }
  }

  @Test func goesOnFromWhatArrived() async throws {
    try await withStage(pieces: 3) { stage in
      stage.say { $0.cutAfter = YouTube.piece + 1 }
      await stage.step()
      #expect(stage.publisher.youTubeProblems[stage.entry.id] == .offline && stage.state.arrived == YouTube.piece)
      stage.say { $0.cutAfter = nil }
      await stage.step()
      #expect(stage.state.starts.count == 1 && stage.state.videos.count == 1)
    }
  }

  /// The place for the bytes ran out after the last piece. Only a person can look now.
  @Test func anUploadNobodyRemembersIsNotStartedAgain() async throws {
    try await withStage { stage in
      stage.say { $0.losesLast = true }
      await stage.step()
      stage.say { $0.forgetsSession = true }
      await stage.step()
      await stage.step()
      let post = try await stage.post()
      #expect(post.status == .unknown && stage.state.starts.count == 1)
    }
  }

  @Test func takingItBackDeletesTheVideoWhileItIsPrivate() async throws {
    try await withStage { stage in
      await stage.step()
      try await stage.publisher.recall(stage.entry, in: stage.library)
      #expect(stage.state.videos.isEmpty)
      let open = try await stage.library.store.cancelApproval(stage.entry.id, at: .now)
      #expect(open.posts[0].status == .awaitingApproval)
    }
    try await withStage { stage in
      await stage.step()
      stage.say { $0.videos["V1"] = "public" }
      await #expect(throws: StoreError.notEditable) { try await stage.publisher.recall(stage.entry, in: stage.library) }
      let post = try await stage.post()
      #expect(post.status == .published && stage.state.videos == ["V1": "public"])
    }
  }

  @Test func aVideoKeptPrivateIsSaidAndAnotherTryReplacesIt() async throws {
    try await withStage(due: .now.addingTimeInterval(120)) { stage in
      await stage.step()
      await stage.step(at: .now.addingTimeInterval(120 + 3700))
      let kept = try await stage.post()
      #expect(kept.status == .unknown && kept.delivery.failure == "private")
      try await stage.publisher.settle(kept, wasPublished: false, in: stage.library)
      try await stage.library.store.retry(kept.id, at: .now)
      await stage.step()
      #expect(stage.state.videos == ["V2": "public"], "the private one is gone, and this one is for right now")
    }
  }

  /// Every way of asking the wrong channel: it would call the video gone, and it is not.
  @Test func anotherChannelNeitherGetsTheReelNorAnswersForIt() async throws {
    try await withStage { stage in
      try await stage.library.store.know([.youtube: "A"])
      try stage.connect("B")
      await stage.step()
      #expect(stage.state.starts.isEmpty && stage.publisher.youTubeProblems[stage.entry.id] == .otherAccount(.youtube))
    }
    try await withStage(due: .now.addingTimeInterval(120)) { stage in
      await stage.step()
      try stage.connect("B")
      await #expect(throws: YouTubeError.otherChannel("قناة A")) { try await stage.publisher.recall(stage.entry, in: stage.library) }
      let still = try await stage.post()
      #expect(still.isHandedOver && stage.state.videos == ["V1": "private"])
      await stage.step(at: .now.addingTimeInterval(130))
      let due = try await stage.post()
      #expect(due.status == .scheduled && stage.publisher.youTubeProblems[stage.entry.id] == .youTubeUnseen)
      try stage.connect("A")
      try await stage.publisher.recall(stage.entry, in: stage.library)
      #expect(stage.state.videos.isEmpty)
    }
  }

  /// Whatever renewed the approval, the video that is on its way out is the one to take back.
  @Test func takingBackDoesNotDependOnTheApproval() async throws {
    try await withStage { stage in
      await stage.step()
      let post = try await stage.post()
      try await stage.library.store.approveAgain([post.id], at: .now)
      try await stage.publisher.recall(stage.entry, in: stage.library)
      #expect(stage.state.videos.isEmpty)
    }
  }

  /// YouTube would make it public at once.
  @Test func theRestOfALateReelIsNotSent() async throws {
    let due = Date.now.addingTimeInterval(120)
    try await withStage(due: due) { stage in
      stage.say { $0.cutAfter = YouTube.piece }
      await stage.step()
      stage.say { $0.cutAfter = nil }
      await stage.step(at: due.addingTimeInterval(3 * 86400))
      let post = try await stage.post()
      #expect(post.status == .missed && stage.state.videos.isEmpty)
    }
    // The time runs out while it is on its way.
    try await withStage(due: due, pieces: 3) { stage in
      stage.say { $0.takes = 0.6 }
      await stage.step(at: due.addingTimeInterval(Post.latestStart - 0.5))
      // On a slow Mac it can run out before anything was sent, and then the next minute's look says so.
      _ = try await stage.library.store.library(at: due.addingTimeInterval(Post.latestStart + 60))
      let post = try await stage.post()
      #expect(post.status == .missed && stage.state.videos.isEmpty)
    }
  }

  /// The user looked and it was not there. The next try starts clean, and the other reels do not wait for it.
  @Test func anUploadThatIsForgottenDoesNotBlockAnything() async throws {
    try await withStage(pieces: 1, reels: 2) { stage in
      stage.say { $0.losesLast = true }
      await stage.step()
      stage.say { ($0.losesLast, $0.forgetsSession) = (false, true) }
      await stage.step()
      let lost = try await stage.post()
      #expect(lost.status == .unknown && lost.canBeSettled(at: .now))
      try await stage.publisher.settle(lost, wasPublished: false, in: stage.library)
      try await stage.library.store.retry(lost.id, at: .now)
      await stage.step()
      await stage.step(at: .now.addingTimeInterval(10))
      let (first, second) = (try await stage.post(), try await stage.post(1))
      #expect(first.status == .published && second.delivery.deliveredAt != nil)
    }
  }

  /// They may have looked at the wrong channel. The right one can still say.
  @Test func notThereIsNotBelievedWhileTheRightChannelCanBeAsked() async throws {
    try await withStage { stage in
      stage.say { $0.losesLast = true }
      await stage.step()
      stage.say { ($0.losesLast, $0.forgetsSession) = (false, true) }
      await stage.step()
      let lost = try await stage.post()
      #expect(lost.status == .unknown)
      stage.say { $0.forgetsSession = false }
      try stage.connect("B")
      await #expect(throws: YouTubeError.otherChannel("قناة A")) {
        try await stage.publisher.settle(lost, wasPublished: false, in: stage.library)
      }
      try stage.connect("A")
      try await stage.publisher.settle(lost, wasPublished: false, in: stage.library)
      #expect(stage.state.videos.isEmpty, "it was there after all, and private")
    }
  }

  @Test func whatWasNotThereIsNotLeftOnTheChannel() async throws {
    let due = Date.now.addingTimeInterval(120)
    try await withStage(due: due) { stage in
      await stage.step()
      await stage.step(at: due.addingTimeInterval(3700))
      let kept = try await stage.post()
      try await stage.publisher.settle(kept, wasPublished: false, in: stage.library)
      let post = try await stage.post()
      #expect(stage.state.videos.isEmpty && post.status == .failed && post.delivery.url == nil)
      #expect(post.failureText?.contains("Meta") == false)
    }
  }

  @Test func aKeyThatEndsOnTheWayIsRenewed() async throws {
    try await withStage(pieces: 3) { stage in
      stage.say { $0.keyEnds = true }
      await stage.step()
      #expect(stage.state.videos.count == 1 && stage.publisher.youTubeProblems.isEmpty)
    }
  }

  /// It goes out by itself, so that is what is said, and only once its time came.
  @Test func anEndedSignInIsSaidWhenTheResultIsMissing() async throws {
    let due = Date.now.addingTimeInterval(120)
    try await withStage(due: due) { stage in
      await stage.step()
      try stage.publisher.disconnectYouTube()
      await stage.step()
      #expect(stage.publisher.youTubeProblems.isEmpty)
      await stage.step(at: due.addingTimeInterval(60))
      #expect(stage.publisher.youTubeProblems[stage.entry.id] == .youTubeUnseen)
      await #expect(throws: YouTubeError.expired) { try await stage.publisher.recall(stage.entry, in: stage.library) }
      #expect(Failure.publishing(YouTubeError.expired).contains("هينزل"))
    }
  }

  /// A long upload must not hold what is due on Instagram.
  @Test func theOtherLaneDoesNotWait() async throws {
    try await withStage(pieces: 3) { stage in
      stage.say { $0.isHeld = true }
      let upload = Task { await stage.publisher.step(in: stage.library, [.youTube]) }
      while !stage.publisher.isUploading { try await Task.sleep(for: .milliseconds(5)) }
      await stage.publisher.step(in: stage.library, [.service])
      #expect(stage.publisher.isUploading && stage.state.videos.isEmpty)
      let model = AppModel(publisher: stage.publisher) { stage.library }
      let (stays, leaves) = (await model.canQuit { $0 == .uploading ? .cancel : .save }, await model.canQuit { _ in .discard })
      #expect(!stays && leaves, "closing the app would stop it, so that is asked")
      stage.say { $0.isHeld = false }
      await upload.value
      #expect(!stage.publisher.isUploading && stage.state.videos.count == 1)
    }
  }

  @Test func saysWhatIsMissing() async throws {
    try await withStage(connected: false) { stage in
      await stage.step()
      #expect(stage.publisher.youTubeProblems[stage.entry.id] == .notConnected(.youtube) && stage.publisher.channel == nil)
    }
    try await withStage { stage in
      stage.say { $0.isSignedOut = true }
      await stage.step()
      #expect(stage.publisher.youTubeProblems[stage.entry.id] == .youTubeExpired)
      let post = try await stage.post()
      #expect(!post.isHandedOver)
    }
  }

  /// From this Mac, because the service has nothing to do with YouTube. Private videos are nobody's views.
  @Test func theChannelsNumbersAreCountedToo() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
    defer {
      try? FileManager.default.removeItem(at: directory)
      for name in SecretName.allCases { try? secrets.remove(name) }
    }
    func connect(_ channel: String) throws {
      let keys = YouTubeKeys(clientID: "c", clientSecret: "s", refreshToken: "r", channel: channel, channelID: channel)
      try secrets.set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .youtube)
    }
    try connect("A")
    let views = OSAllocatedUnfairLock(initialState: 100)
    let isAllowed = OSAllocatedUnfairLock(initialState: false)
    let fake = FakeHTTP { call, _ in
      switch call.path {
      case "/token": .json(#"{"access_token": "T"}"#)
      case let path where path.contains("/channels"): .json(#"{"items": [{"contentDetails": {"relatedPlaylists": {"uploads": "UU"}}, "statistics": {"subscriberCount": "1230", "viewCount": "9000"}, "snippet": {"publishedAt": "2025-10-01T10:00:00Z"}}]}"#)
      case let path where path.contains("/v2/reports"):
        isAllowed.withLock(\.self)
          ? path.contains("startDate=2025-10-01") ? .json(#"{"rows": [["2025-10-03", 12, 4, 1]]}"#) : .json(#"{"columnHeaders": []}"#)
          : .json(#"{"error": {"errors": [{"reason": "insufficientPermissions"}]}}"#, 403)
      case let path where path.contains("/playlistItems") && path.contains("pageToken"): .json(#"{"items": [{"contentDetails": {"videoId": "v2"}}]}"#)
      case let path where path.contains("/playlistItems"): .json(#"{"items": [{"contentDetails": {"videoId": "v1"}}], "nextPageToken": "N"}"#)
      default:
        .json(#"{"items": [{"id": "v1", "snippet": {"title": "فيديو", "publishedAt": "2026-11-01T10:00:00Z"}, "statistics": {"viewCount": "\#(views.withLock(\.self))", "commentCount": "3"}, "status": {"privacyStatus": "public"}}, {"id": "v2", "snippet": {"title": "خاص", "publishedAt": "2026-11-01T10:00:00Z"}, "status": {"privacyStatus": "private"}}]}"#)
      }
    }
    let library = try Library(directory: directory)
    let publisher = Publisher(replies: Replies(secrets: secrets, http: fake.http, script: { nil }, pause: {}), secrets: secrets, http: fake.http)
    let now = Date.now
    await publisher.pullYouTubeNumbers(to: library.store, now: now.addingTimeInterval(-3 * 86400))
    #expect(publisher.lacksYouTubeHistory)
    isAllowed.withLock { $0 = true }
    views.withLock { $0 = 150 }
    await publisher.pullYouTubeNumbers(to: library.store, now: now.addingTimeInterval(-2 * 86400))
    await publisher.pullYouTubeNumbers(to: library.store, now: now.addingTimeInterval(-2 * 86400 + 3600))
    let asked = await fake.calls.filter { $0.path.contains("/videos") }.count
    #expect(asked == 2, "not every half an hour")
    let read = try await library.store.numbers(at: now)
    #expect(read.media.map(\.id) == ["v1"] && Stats(read, files: [], period: .week, platform: .youtube, now: now).views.total == 50)
    #expect(!publisher.lacksYouTubeHistory && read.past == [.init(platform: .youtube, day: "2025-10-03", views: 12, followers: 3)])
    let row = Totals(read).rows.first
    #expect(Totals(read).rows.count == 1 && row?.followers == 1230 && row?.views == 9000 && row?.posts == 1)
    #expect(await fake.calls.contains { $0.path.contains("v1,v2") || $0.path.contains("v1%2Cv2") }, "from both pages")
    // The service is still asked from its own last day, and another Instagram account does not take these away.
    #expect(try await library.store.lastNumberDay() == "2026-01-01")
    _ = try await library.store.startNumbers(for: "1")
    #expect(try await library.store.startNumbers(for: "2"))
    let kept = try await library.store.numbers(at: now)
    #expect(kept.media.count == 1)
    try connect("B")
    await publisher.pullYouTubeNumbers(to: library.store, now: now)
    let other = try await library.store.numbers(at: now)
    #expect(other.numbers.count == 1, "only the new channel's")
  }

  @Test func isOfferedOnlyWithAChannel() {
    #expect(!Platform.offered(youTube: false).contains(.youtube) && Platform.offered(youTube: true).contains(.youtube))
  }
}
