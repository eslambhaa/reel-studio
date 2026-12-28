import Foundation
import ReelStudioCore
import Testing
import os

@testable import ReelStudio

private let piece = Upload.piece

/// Remembers orders and files, as the customer's service does.
private final class FakeService: Sendable {
  struct State {
    var orders: [String: String] = [:]  // id: JSON line
    var files: [String: Int] = [:]
    var isOffline = false
    var losesAnswers = false
    var facebook = true
    var account = "100"
    var version = 5
    var cancels: [String: Int] = [:]
    var stopAtPiece: Int?
    var store = "one"
    var hasNoFile = false
    var isFull = false
    var losesCancels = false
    var isGone = false
    var address = "mine"
    var isOldOffline = false
    var isOldGone = false
    var failsStatus = false
    var disconnects = 0
    var drops: [String] = []
  }
  let state = OSAllocatedUnfairLock(initialState: State())

  func answer(_ call: FakeHTTP.Call) -> FakeHTTP.Answer {
    state.withLock { state in
      if call.path.hasPrefix("/client/v4") {
        if call.path.contains("d1/database") { return .json(#"{"result": [{"uuid": "d", "name": "reel-studio"}]}"#) }
        if call.path.contains("kv/namespaces") { return .json(#"{"result": [{"id": "k", "title": "reel-studio"}]}"#) }
        if call.path.hasSuffix("workers/subdomain") { return .json(#"{"result": {"subdomain": "\#(state.address)"}}"#) }
        return .json(#"{"result": [{"id": "acc"}]}"#)
      }
      if state.isOffline || (state.isOldOffline && call.host.contains("mine")) { return .offline }
      if state.isGone || (state.isOldGone && call.host.contains("mine")) { return .json("", 404) }
      if state.failsStatus && call.path == "/status" { return .json("", 500) }
      let id = String(call.path.dropFirst("/posts/".count).prefix(36))
      switch (call.method, call.path) {
      case ("GET", "/status"):
        let page = state.facebook ? #""صفحتي""# : "null"
        return .json(#"{"version": \#(state.version), "connected": true, "lastEvent": "2026-12-27T12:00:00.000Z", "account": \#(state.account.isEmpty ? "null" : "\"\(state.account)\""), "facebook": \#(page), "page": \#(state.facebook ? "\"900\"" : "null"), "reels": 0}"#)
      case ("GET", "/posts"): return .json(#"{"ok": true, "store": "\#(state.store)", "posts": [\#(state.orders.values.joined(separator: ","))]}"#)
      case ("PUT", let path) where path.hasPrefix("/posts/"):
        if state.hasNoFile { return .json(#"{"ok": false, "error": "no file"}"#, 400) }
        let attempt = call.body.firstMatch(of: /"attempt":(\d+)/).map { String($0.1) } ?? "0"
        state.orders[id] = #"{"id": "\#(id)", "attempt": \#(attempt), "state": "waiting"}"#
        return state.losesAnswers ? .offline : .json(#"{"ok": true}"#)
      case ("DELETE", let path) where path.hasPrefix("/posts/"):
        if state.orders[id]?.contains("publish") == true { return .json(#"{"ok": false}"#, 409) }
        let attempt = call.path.firstMatch(of: /attempt=(\d+)/).map { String($0.1) } ?? "0"
        state.orders[id] = #"{"id": "\#(id)", "attempt": \#(attempt), "state": "cancelled"}"#
        state.cancels[id, default: 0] += 1
        return state.losesCancels ? .offline : .json(#"{"ok": true, "kept": \#(state.version >= 7 && path.contains("keep=1"))}"#)
      case ("DELETE", let path) where path.hasPrefix("/files/"):
        state.drops.append(path)
        return .json(#"{"ok": true}"#)
      case ("DELETE", "/connection"):
        state.disconnects += 1
        return .json(#"{"ok": true}"#)
      case ("PUT", let path) where path.hasPrefix("/files/"):
        if let stop = state.stopAtPiece, path.hasSuffix("/\(stop)") { return .offline }
        if state.isFull { return .json(#"{"ok": false, "error": "full"}"#, 507) }
        state.files[path, default: 0] += 1
        return .json(#"{"ok": true}"#)
      case ("GET", let path) where path.hasPrefix("/log"): return .json(#"{"ok": true, "rows": []}"#)
      default: return .json(#"{"ok": true, "bad": []}"#)
      }
    }
  }
  func say(_ post: Post, _ word: String) {
    state.withLock { $0.orders[post.id.uuidString] = #"{"id": "\#(post.id)", "attempt": \#(post.attempt), "state": "\#(word)", "url": "https://example.com/r"}"# }
  }
}

@MainActor private struct Stage {
  let publisher: Publisher
  let replies: Replies
  let library: Library
  let service: FakeService
  let entry: ReelEntry

  func posts() async throws -> [Post] { try await library.store.posts() }
  func one(_ platform: Platform) async throws -> Post { try #require(try await posts().first { $0.platform == platform }) }
  func step(at now: Date = .now) async { await publisher.step(in: library, now: now) }
}

@MainActor private func withStage(
  on platforms: Set<Platform> = [.instagram, .facebook], due: Date = .now.addingTimeInterval(7200), size: Int = piece * 2 + 10,
  installed: Bool = true, _ body: (Stage) async throws -> Void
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
  try Data(count: size).write(to: folder.appending(path: "video.mp4"))
  try Data("cover".utf8).write(to: folder.appending(path: "cover-1.jpg"))
  let reel = Reel(id: id, title: "ريل", videoPath: "media/\(id)/video.mp4", coverPath: "media/\(id)/cover-1.jpg", caption: "ك")
  let start = min(Date.now, due.addingTimeInterval(-60))
  let draft = try await library.store.save(ReelDraft(reel: reel, platforms: platforms, scheduledAt: due), at: start)
  let entry = try await library.store.approve(draft, at: start)
  let service = FakeService()
  let fake = FakeHTTP { call, _ in service.answer(call) }
  let replies = Replies(secrets: secrets, http: fake.http, script: { Data("s".utf8) }, pause: {})
  if installed { try await replies.install(key: "k", in: library.store) }
  let publisher = Publisher(replies: replies, secrets: secrets, http: fake.http)
  try await body(Stage(publisher: publisher, replies: replies, library: library, service: service, entry: entry))
}

@MainActor @Suite struct PublisherTests {
  @Test func handsOverBothPlatformsFromOneVideo() async throws {
    try await withStage { stage in
      await stage.step()
      let posts = try await stage.posts()
      #expect(posts.allSatisfy { $0.isHandedOver && $0.delivery.deliveredAt != nil && $0.status == .scheduled })
      let state = stage.service.state.withLock(\.self)
      #expect(state.orders.count == 2)
      #expect(state.files.count == 6 && state.files.values.allSatisfy { $0 == 1 })  // 3 pieces, the cover, and two ends
      #expect(stage.publisher.steps.isEmpty && stage.publisher.problems.isEmpty)
      let folder = try #require(stage.library.media.url(stage.entry.reel.videoPath)).deletingLastPathComponent()
      #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["video.mp4", "cover-1.jpg"], "sent as it is, and left as it was")
      await stage.step()
      #expect(stage.service.state.withLock(\.files.count) == 6)
    }
  }

  @Test func goesOnFromTheLastPiece() async throws {
    try await withStage(on: [.instagram]) { stage in
      stage.service.state.withLock { $0.stopAtPiece = 2 }
      await stage.step()
      #expect(stage.publisher.problems[stage.entry.id] == .offline)
      let seen1 = try await stage.one(.instagram)
      #expect(seen1.delivery.sentAt == nil, "not sent before the whole video is there")
      stage.service.state.withLock { $0.stopAtPiece = nil }
      await stage.step()
      let files = stage.service.state.withLock(\.files).filter { !$0.key.hasSuffix("meta") }
      #expect(files.filter { $0.key.hasSuffix("/1") || $0.key.hasSuffix("/2") }.values.allSatisfy { $0 == 1 })
      let seen2 = try await stage.one(.instagram)
      #expect(seen2.delivery.deliveredAt != nil)
    }
  }

  /// It arrived, and the answer did not. Days later the service says what happened.
  @Test func aLostAnswerIsNotAMissedReel() async throws {
    try await withStage(on: [.instagram], due: .now.addingTimeInterval(60)) { stage in
      stage.service.state.withLock { $0.losesAnswers = true }
      await stage.step()
      let post = try await stage.one(.instagram)
      #expect(post.isHandedOver && post.delivery.deliveredAt == nil)
      let late = Date.now.addingTimeInterval(5 * 86400)
      stage.service.state.withLock { $0.isOffline = true }
      await stage.step(at: late)
      let seen3 = try await stage.one(.instagram)
      #expect(seen3.status == .scheduled)
      stage.service.state.withLock { $0.isOffline = false }
      stage.service.say(post, "published")
      await stage.step(at: late)
      let after = try await stage.one(.instagram)
      #expect(after.status == .published && after.delivery.url?.absoluteString == "https://example.com/r")
    }
  }

  @Test func aServiceThatNeverGotItMeansMissed() async throws {
    try await withStage(on: [.instagram], due: .now.addingTimeInterval(60)) { stage in
      await stage.step()
      stage.service.state.withLock { $0.orders = [:] }
      await stage.step()
      #expect(stage.service.state.withLock(\.orders.count) == 1, "a new service gets it again")
      stage.service.state.withLock { $0.orders = [:] }
      await stage.step(at: .now.addingTimeInterval(3 * 3600))
      let seen4 = try await stage.one(.instagram)
      #expect(seen4.status == .missed)
    }
  }

  @Test func recallingLetsTheReelBeChanged() async throws {
    try await withStage { stage in
      await stage.step()
      let entry = stage.entry
      try await stage.publisher.recall(entry, in: stage.library)
      #expect(stage.service.state.withLock(\.cancels.count) == 2)
      let open = try await stage.library.store.cancelApproval(entry.id, at: .now)
      #expect(open.posts.allSatisfy { $0.status == .awaitingApproval })
      let upload = try await stage.library.store.upload(of: entry.id)
      #expect(upload == nil)
    }
  }

  /// Opened to change a word: the video is already there, so it does not go up again.
  @Test func aChangedCaptionDoesNotSendTheVideoAgain() async throws {
    for (version, isKept) in [(7, true), (6, false)] {
      try await withStage(on: [.instagram]) { stage in
        stage.service.state.withLock { $0.version = version }
        await stage.step()
        let store = stage.library.store, id = stage.entry.id
        #expect(stage.service.state.withLock(\.files.count) == 6)
        try await stage.publisher.recall(stage.entry, in: stage.library, forEditing: true)
        #expect(stage.service.state.withLock(\.drops).isEmpty == isKept)
        var draft = try await store.cancelApproval(id, at: .now).draft
        draft.reel.caption = "كابشن جديد"
        let again = try await store.approve(try await store.save(draft, at: .now), at: .now)
        await stage.step()
        let post = try await stage.one(.instagram)
        #expect(post.delivery.deliveredAt != nil)
        #expect(stage.service.state.withLock(\.files.count) == (isKept ? 6 : 12), "service \(version)")
        // Another cover is another set of files. The old ones do not stay behind.
        guard isKept else { return }
        try await stage.publisher.recall(again, in: stage.library, forEditing: true)
        draft = try await store.cancelApproval(id, at: .now).draft
        draft.reel.coverPath = nil
        _ = try await store.approve(try await store.save(draft, at: .now), at: .now)
        await stage.step()
        #expect(stage.service.state.withLock(\.drops.count) == 2, "the video and its cover")
      }
    }
  }

  @Test func withoutInternetNothingIsRecalled() async throws {
    try await withStage(on: [.instagram]) { stage in
      await stage.step()
      stage.service.state.withLock { $0.isOffline = true }
      await #expect(throws: ServiceError.offline) { try await stage.publisher.recall(stage.entry, in: stage.library) }
      let seen5 = try await stage.one(.instagram)
      #expect(seen5.isHandedOver)
    }
  }

  /// Instagram has started. Facebook was taken back a moment ago, and must still go out.
  @Test func recallingTooLateSaysSoAndKeepsTheRest() async throws {
    try await withStage { stage in
      await stage.step()
      let sent = try await stage.posts()
      stage.service.say(sent[1], "publishing")
      await #expect(throws: StoreError.notEditable) { try await stage.publisher.recall(stage.entry, in: stage.library) }
      let after = try await stage.posts()
      #expect(after.first { $0.id == sent[1].id }?.status == .publishing)
      let other = try #require(after.first { $0.id == sent[0].id })
      #expect(other.status == .scheduled && other.attempt > sent[0].attempt)
      await stage.step()
      let last = try await stage.posts()
      #expect(last.first { $0.id == other.id }?.delivery.deliveredAt != nil)
    }
  }

  @Test func saysWhatIsMissing() async throws {
    try await withStage(installed: false) { stage in
      await stage.step()
      #expect(stage.publisher.problems[stage.entry.id] == .noService)
    }
    try await withStage { stage in
      stage.service.state.withLock { $0.facebook = false }
      await stage.step()
      #expect(stage.publisher.problems[stage.entry.id] == .notConnected(.facebook))
      let seen6 = try await stage.one(.instagram)
      #expect(seen6.delivery.deliveredAt != nil, "Instagram does not wait for Facebook")
    }
    try await withStage(due: .now.addingTimeInterval(45 * 86400)) { stage in
      await stage.step()
      #expect(stage.publisher.problems[stage.entry.id] == .tooEarly)
      #expect(stage.service.state.withLock(\.files).isEmpty)
    }
  }

  @Test func theUserSettlesWhatNobodyKnows() async throws {
    for wasPublished in [true, false] {
      try await withStage(on: [.instagram]) { stage in
        await stage.step()
        stage.service.say(try await stage.one(.instagram), "unknown")
        await stage.step()
        let post = try await stage.one(.instagram)
        #expect(post.status == .unknown)
        try await stage.publisher.settle(post, wasPublished: wasPublished, in: stage.library)
        let after = try await stage.one(.instagram)
        #expect(after.status == (wasPublished ? .published : .failed))
        #expect(stage.service.state.withLock(\.cancels.count) == (wasPublished ? 0 : 1))
      }
    }
  }

  @Test func tiktokIsLeftToTheUser() async throws {
    try await withStage(on: [.tiktok]) { stage in
      await stage.step()
      #expect(stage.service.state.withLock(\.orders.isEmpty) && stage.publisher.problems.isEmpty)
    }
  }

  /// The service's database is a new one, and the time has passed. It may be out, so nothing goes again by itself.
  @Test func aServiceThatForgotIsNotTakenAsANo() async throws {
    try await withStage(on: [.instagram], due: .now.addingTimeInterval(60)) { stage in
      await stage.step()
      stage.service.state.withLock { ($0.orders, $0.store) = ([:], "two") }
      await stage.step(at: .now.addingTimeInterval(300))
      let post = try await stage.one(.instagram)
      #expect(post.status == .unknown)
      let orders = stage.service.state.withLock(\.orders)
      #expect(orders.isEmpty)
    }
  }

  @Test func filesThatAreGoneAreSentAgainButNotAtTheFirstWord() async throws {
    try await withStage(on: [.instagram]) { stage in
      stage.service.state.withLock { $0.hasNoFile = true }
      for _ in 0..<3 { await stage.step() }
      let once = stage.service.state.withLock(\.files.count)
      #expect(once == 6)
      stage.service.state.withLock { $0.hasNoFile = false }
      await stage.step()
      #expect(stage.service.state.withLock(\.files.count) == once * 2)
      let post = try await stage.one(.instagram)
      #expect(post.delivery.deliveredAt != nil)
    }
  }

  @Test func aLostAnswerToACancelIsOrderedAgain() async throws {
    try await withStage(on: [.instagram]) { stage in
      await stage.step()
      stage.service.state.withLock { $0.losesCancels = true }
      await #expect(throws: ServiceError.offline) { try await stage.publisher.recall(stage.entry, in: stage.library) }
      stage.service.state.withLock { $0.losesCancels = false }
      await stage.step()
      let post = try await stage.one(.instagram)
      #expect(post.delivery.deliveredAt != nil && post.attempt > stage.entry.posts[0].attempt)
      let orders = stage.service.state.withLock(\.orders)
      #expect(orders.values.allSatisfy { $0.contains("waiting") })
    }
  }

  @Test func onePlatformIsStoppedAndTheOtherStays() async throws {
    try await withStage { stage in
      await stage.step()
      let out = try await stage.one(.instagram)
      stage.service.say(out, "published")
      await stage.step()
      let other = try await stage.one(.facebook)
      try await stage.publisher.stop(other, in: stage.library)
      let left = try await stage.posts()
      #expect(left.map(\.platform) == [.instagram] && left[0].status == .published)
    }
  }

  @Test func aFullServiceIsNamedAndUnfinishedFilesAreDropped() async throws {
    try await withStage(on: [.instagram]) { stage in
      stage.service.state.withLock { $0.stopAtPiece = 1 }
      await stage.step()
      stage.service.state.withLock { ($0.stopAtPiece, $0.isFull) = (nil, true) }
      await stage.step()
      #expect(stage.publisher.problems[stage.entry.id] == .full)
      try await stage.publisher.recall(stage.entry, in: stage.library)
      let drops = stage.service.state.withLock(\.drops)
      #expect(drops.contains { $0.contains("pieces=3") })
    }
  }

  /// Two services would answer everyone twice, and the old one would publish what was changed since.
  @Test func movingToAnotherAccountStopsTheOldServiceFirst() async throws {
    for isReachable in [true, false] {
      try await withStage(on: [.instagram]) { stage in
        await stage.step()
        stage.service.state.withLock { ($0.address, $0.isOldOffline) = ("other", !isReachable) }
        let store = stage.library.store
        if isReachable {
          try await stage.replies.install(key: "k2", in: store)
          #expect(stage.service.state.withLock(\.disconnects) == 1)
          let post = try await stage.one(.instagram)
          #expect(!post.isHandedOver && post.status == .scheduled && post.attempt > stage.entry.posts[0].attempt)
          let upload = try await store.upload(of: stage.entry.id)
          #expect(upload == nil)
        } else {
          await #expect(throws: InstallError.oldServiceStillOn) { try await stage.replies.install(key: "k2", in: store) }
        }
        let address = try await store.setting(.serviceAddress, as: URL.self)
        #expect(address?.host()?.contains(isReachable ? "other" : "mine") == true)
      }
    }
  }

  /// The first look at the new database failed halfway. The second must not take it for the old one.
  @Test func aNewDatabaseIsNoticedEvenWhenThatLookFails() async throws {
    try await withStage(on: [.instagram], due: .now.addingTimeInterval(60)) { stage in
      await stage.step()
      stage.service.state.withLock { ($0.orders, $0.store, $0.failsStatus) = ([:], "two", true) }
      await stage.step(at: .now.addingTimeInterval(300))
      stage.service.state.withLock { $0.failsStatus = false }
      await stage.step(at: .now.addingTimeInterval(360))
      let post = try await stage.one(.instagram)
      let orders = stage.service.state.withLock(\.orders)
      #expect(post.status == .unknown && orders.isEmpty)
    }
  }

  /// The user deleted the old service, as we tell them to, after the reel's time.
  @Test func aDeletedServiceMayHavePublishedWhatWasDue() async throws {
    try await withStage(on: [.instagram], due: .now.addingTimeInterval(1)) { stage in
      await stage.step()
      try await Task.sleep(for: .seconds(1.1))
      stage.service.state.withLock { ($0.address, $0.isOldGone, $0.orders) = ("other", true, [:]) }
      try await stage.replies.install(key: "k2", in: stage.library.store)
      await stage.step()
      let post = try await stage.one(.instagram)
      let orders = stage.service.state.withLock(\.orders)
      #expect(post.status == .unknown && orders.isEmpty)
    }
  }

  /// Approved for one account, and another was connected before it was handed over.
  @Test func anotherAccountDoesNotGetIt() async throws {
    try await withStage(on: [.instagram]) { stage in
      stage.service.state.withLock { $0.isFull = true }
      await stage.step()
      stage.service.state.withLock { ($0.isFull, $0.account) = (false, "200") }
      await stage.step()
      let orders = stage.service.state.withLock(\.orders)
      #expect(orders.isEmpty && stage.publisher.problems[stage.entry.id] == .otherAccount(.instagram))
      // Moving the service renews the approval, and not for whom it was.
      let post = try await stage.one(.instagram)
      try await stage.library.store.approveAgain([post.id], at: .now)
      await stage.step()
      #expect(stage.service.state.withLock(\.orders).isEmpty)
      let open = try await stage.library.store.cancelApproval(stage.entry.id, at: .now)
      _ = try await stage.library.store.approve(open, at: .now)
      await stage.step()
      #expect(stage.service.state.withLock(\.orders).count == 1, "approved again, for this one")
    }
  }

  /// The old service lost its database: what was due may be out, also when the service moves.
  @Test func movingFromAServiceWithANewDatabaseDoesNotPostAgain() async throws {
    let due = Date.now.addingTimeInterval(1)
    try await withStage(on: [.instagram], due: due) { stage in
      await stage.step()
      try await Task.sleep(for: .seconds(1.1))
      stage.service.state.withLock { ($0.store, $0.orders, $0.address) = ("two", [:], "other") }
      try await stage.replies.install(key: "k", in: stage.library.store)
      let post = try await stage.one(.instagram)
      #expect(post.status == .unknown)
    }
  }

  /// Facebook is on at first and needs a page, so this is most people's first reel.
  @Test func aPlatformThatWasNeverConnectedIsSaidAndNotOrdered() async throws {
    for missing in [Platform.facebook, .instagram] {
      try await withStage(installed: false) { stage in
        stage.service.state.withLock { if missing == .facebook { $0.facebook = false } else { $0.account = "" } }
        try await stage.replies.install(key: "k", in: stage.library.store)
        await stage.step()
        let (out, other) = (try await stage.one(missing), try await stage.one(missing == .facebook ? .instagram : .facebook))
        #expect(!out.isHandedOver && stage.publisher.problems[stage.entry.id] == .notConnected(missing))
        #expect(other.delivery.deliveredAt != nil)
      }
    }
  }

  @Test func aCarouselSendsItsPicturesAndNoVideo() async throws {
    try await withStage(on: [.instagram]) { stage in
      let id = UUID()
      let folder = try #require(stage.library.media.url("media/\(id)"))
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var reel = Reel(id: id, title: "صور", videoPath: "", caption: "ك")
      for name in ["slide-1.jpg", "slide-2.jpg"] {
        try Data(name.utf8).write(to: folder.appending(path: name))
        reel.slides.append("media/\(id)/\(name)")
      }
      try await stage.library.store.delete(stage.entry.id)
      let draft = ReelDraft(reel: reel, platforms: [.instagram], scheduledAt: .now.addingTimeInterval(7200))
      #expect(draft.problems(video: nil, now: .now).isEmpty, "it has no video to miss")
      let approved = try await stage.library.store.approve(try await stage.library.store.save(draft, at: .now), at: .now)
      #expect(approved.reel.slides == reel.slides)
      stage.service.state.withLock { $0.version = 4 }
      await stage.step()
      #expect(stage.publisher.problems[id] == .oldService && stage.service.state.withLock(\.files).isEmpty)
      stage.service.state.withLock { $0.version = 5 }
      await stage.step()
      let post = try await stage.one(.instagram)
      let files = stage.service.state.withLock(\.files)
      #expect(post.delivery.deliveredAt != nil)
      #expect(files.count == 4 && files.values.allSatisfy { $0 == 1 }, "a piece and an end for each")
      try await stage.publisher.recall(approved, in: stage.library)
      #expect(stage.service.state.withLock(\.drops).count == 2)
    }
  }
}
