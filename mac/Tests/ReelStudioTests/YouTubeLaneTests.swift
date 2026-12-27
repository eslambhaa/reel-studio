import Foundation
import ReelStudioCore
import Testing
import os

@testable import ReelStudio

/// YouTube, as far as an upload can tell.
private final class FakeYouTube: Sendable {
  struct State {
    var arrived = 0
    var videos: [String: String] = [:]  // id: where it is
    var starts: [String] = []
    var losesLast = false
    var isOffline = false
    var isSignedOut = false
    var forgetsSession = false
    var cutAfter: Int?
  }
  let state = OSAllocatedUnfairLock(initialState: State())
  let size: Int
  init(size: Int) { self.size = size }

  func answer(_ call: FakeHTTP.Call) -> FakeHTTP.Answer {
    state.withLock { state in
      if state.isOffline { return .offline }
      if call.path == "/token" {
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
          state.arrived = last + 1
          if state.arrived >= size, state.videos[id] == nil {
            state.videos[id] = state.starts.last?.contains(#""public""#) == true ? "public" : "private"
            if state.losesLast { return .offline }
          }
        }
        if state.arrived >= size { return .json(#"{"id": "\#(id)"}"#, 201) }
        return .answer("", 308, state.arrived == 0 ? [:] : ["Range": "bytes=0-\(state.arrived - 1)"])
      }
      let id = call.path.firstMatch(of: /[?&]id=(\w+)/).map { String($0.1) } ?? ""
      if call.method == "DELETE" {
        state.videos[id] = nil
        return .json("", 204)
      }
      guard let place = state.videos[id] else { return .json(#"{"items": []}"#) }
      return .json(#"{"items": [{"status": {"uploadStatus": "processed", "privacyStatus": "\#(place)"}}]}"#)
    }
  }
}

@MainActor private struct Stage {
  let publisher: Publisher
  let library: Library
  let youTube: FakeYouTube
  let entry: ReelEntry
  func post() async throws -> Post { try #require(try await library.store.posts().first) }
  func step(at now: Date = .now) async { await publisher.step(in: library, now: now) }
  var state: FakeYouTube.State { youTube.state.withLock(\.self) }
}

@MainActor private func withStage(
  due: Date = .now.addingTimeInterval(7200), pieces: Int = 2, connected: Bool = true, _ body: (Stage) async throws -> Void
) async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
  let secrets = SecretStore(service: "com.eslambahaa.reelstudio.tests.\(UUID())")
  defer {
    try? FileManager.default.removeItem(at: directory)
    for name in SecretName.allCases { try? secrets.remove(name) }
  }
  let library = try Library(directory: directory)
  let id = UUID()
  let folder = directory.appending(path: "media/\(id)")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let size = YouTube.piece * (pieces - 1) + 100
  try Data(count: size).write(to: folder.appending(path: "video.mp4"))
  let reel = Reel(id: id, title: "ريل", videoPath: "media/\(id)/video.mp4", caption: "ك")
  let start = min(Date.now, due.addingTimeInterval(-60))
  let draft = try await library.store.save(ReelDraft(reel: reel, platforms: [.youtube], scheduledAt: due), at: start)
  let entry = try await library.store.approve(draft, at: start)
  if connected {
    let keys = YouTubeKeys(clientID: "c", clientSecret: "s", refreshToken: "r", channel: "قناتي")
    try secrets.set(String(decoding: JSONEncoder().encode(keys), as: UTF8.self), for: .youtube)
  }
  let youTube = FakeYouTube(size: size)
  let fake = FakeHTTP { call, _ in youTube.answer(call) }
  let replies = Replies(secrets: secrets, http: fake.http, script: { nil }, pause: {})
  let publisher = Publisher(replies: replies, secrets: secrets, http: fake.http) { _, _, _ in }
  try await body(Stage(publisher: publisher, library: library, youTube: youTube, entry: entry))
}

@MainActor @Suite struct YouTubeLaneTests {
  @Test func isThereBeforeItsTimeAndPublicAfter() async throws {
    try await withStage { stage in
      #expect(stage.publisher.channel == "قناتي")
      await stage.step()
      let sent = try await stage.post()
      #expect(sent.delivery.deliveredAt != nil && sent.status == .scheduled && stage.state.videos == ["V1": "private"])
      await stage.step()
      #expect(stage.state.starts.count == 1)
      stage.youTube.state.withLock { $0.videos["V1"] = "public" }
      await stage.step(at: .now.addingTimeInterval(7300))
      let out = try await stage.post()
      #expect(out.status == .published && out.delivery.url?.absoluteString == "https://www.youtube.com/shorts/V1")
    }
  }

  /// All of it arrived, and the answer did not.
  @Test func aLostAnswerIsNotASecondVideo() async throws {
    try await withStage { stage in
      stage.youTube.state.withLock { $0.losesLast = true }
      await stage.step()
      let before = try await stage.post()
      #expect(before.isHandedOver && before.delivery.deliveredAt == nil)
      stage.youTube.state.withLock { $0.losesLast = false }
      await stage.step()
      let after = try await stage.post()
      #expect(after.delivery.deliveredAt != nil && stage.state.starts.count == 1 && stage.state.videos.count == 1)
    }
  }

  @Test func goesOnFromWhatArrived() async throws {
    try await withStage(pieces: 3) { stage in
      stage.youTube.state.withLock { $0.cutAfter = YouTube.piece + 1 }
      await stage.step()
      #expect(stage.publisher.youTubeProblems[stage.entry.id] == .offline && stage.state.arrived == YouTube.piece)
      stage.youTube.state.withLock { $0.cutAfter = nil }
      await stage.step()
      #expect(stage.state.starts.count == 1 && stage.state.videos.count == 1)
    }
  }

  /// The place for the bytes ran out after the last piece. Only a person can look now.
  @Test func anUploadNobodyRemembersIsNotStartedAgain() async throws {
    try await withStage { stage in
      stage.youTube.state.withLock { $0.losesLast = true }
      await stage.step()
      stage.youTube.state.withLock { $0.forgetsSession = true }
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
      stage.youTube.state.withLock { $0.videos["V1"] = "public" }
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

  @Test func saysWhatIsMissing() async throws {
    try await withStage(connected: false) { stage in
      await stage.step()
      #expect(stage.publisher.youTubeProblems[stage.entry.id] == .notConnected(.youtube) && stage.publisher.channel == nil)
    }
    try await withStage { stage in
      stage.youTube.state.withLock { $0.isSignedOut = true }
      await stage.step()
      #expect(stage.publisher.youTubeProblems[stage.entry.id] == .youTubeExpired)
      let post = try await stage.post()
      #expect(!post.isHandedOver)
    }
  }

  @Test func isOfferedOnlyWithAChannel() {
    #expect(!Platform.offered(youTube: false).contains(.youtube) && Platform.offered(youTube: true).contains(.youtube))
  }
}
