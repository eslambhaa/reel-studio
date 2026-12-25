import Foundation
import Testing

@testable import ReelStudioCore

let repoRoot = URL(filePath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
  defer { try? FileManager.default.removeItem(at: directory) }
  try await body(directory)
}

func databaseFile(_ directory: URL) -> URL { directory.appending(path: "reelstudio.sqlite") }

func sampleReel(title: String = "3 أخطاء في الإضاءة 💡 (Part 2)", createdAt: Date = .now) -> Reel {
  Reel(
    title: title, videoPath: "/Movies/فيديو.mp4", coverPath: nil, caption: "سطر\nتاني",
    replyKeyword: "إضاءة", replyLink: URL(string: "https://example.com/file?a=1&b=2"), followersOnly: true,
    createdAt: createdAt)
}

extension ReelStore {
  /// Saves a post the way the app does: a draft, then submitted and approved.
  @discardableResult func addApproved(_ reel: Reel, on platform: Platform = .instagram, due: Date) throws -> Post {
    let post = Post(reelID: reel.id, platform: platform, scheduledAt: due)
    try add(post)
    try apply(.submit, to: post.id, at: due)
    return try apply(.approve, to: post.id, at: due)
  }
}

@Suite struct ReelStoreTests {
  @Test func reelSurvivesReopen() async throws {
    try await withTemporaryDirectory { directory in
      let reel = sampleReel()
      try await ReelStore(directory: directory).save(reel)
      #expect(try await ReelStore(directory: directory).reels() == [reel])
    }
  }

  @Test func newestReelComesFirst() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let old = sampleReel(title: "قديم", createdAt: Date(timeIntervalSince1970: 100))
      let new = sampleReel(title: "جديد", createdAt: Date(timeIntervalSince1970: 200))
      try await store.save(new)
      try await store.save(old)
      #expect(try await store.reels().map(\.title) == ["جديد", "قديم"])
    }
  }

  @Test func damagedFileIsKept() async throws {
    try await withTemporaryDirectory { directory in
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let garbage = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
      try garbage.write(to: databaseFile(directory))
      #expect(throws: DatabaseError.damaged) { try ReelStore(directory: directory) }
      #expect(try Data(contentsOf: databaseFile(directory)) == garbage)
    }
  }

  @Test func newerFileIsRefused() async throws {
    try await withTemporaryDirectory { directory in
      _ = try ReelStore(directory: directory)
      try Database(file: databaseFile(directory)).execute("PRAGMA user_version = 999")
      #expect(throws: DatabaseError.newerVersion(999)) { try ReelStore(directory: directory) }
    }
  }

  /// The advice for a broken Mac is "copy the file", so the file alone must hold everything.
  @Test func theMainFileAloneHoldsTheReels() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel()
      try await store.save(reel)
      try await withTemporaryDirectory { copy in
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: databaseFile(directory), to: databaseFile(copy))
        #expect(try await ReelStore(directory: copy).reels() == [reel])
      }
      #expect(try await store.reels().count == 1)  // still open while it was copied
    }
  }

  @Test(arguments: ["-wal", "-journal"]) func aLostMainFileIsNotReplacedByAnEmptyOne(leftover: String) async throws {
    try await withTemporaryDirectory { directory in
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let side = URL(filePath: databaseFile(directory).path + leftover)
      try Data("unsaved work".utf8).write(to: side)
      #expect(throws: DatabaseError.damaged) { try ReelStore(directory: directory) }
      #expect(try Data(contentsOf: side) == Data("unsaved work".utf8))
      #expect(!FileManager.default.fileExists(atPath: databaseFile(directory).path))
    }
  }

  @Test func impossibleVersionIsDamageNotACrash() async throws {
    try await withTemporaryDirectory { directory in
      _ = try ReelStore(directory: directory)
      try Database(file: databaseFile(directory)).execute("PRAGMA user_version = -1")
      #expect(throws: DatabaseError.damaged) { try ReelStore(directory: directory) }
    }
  }

  @Test func oneUnreadableRowDoesNotHideTheRest() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel()
      try await store.save(reel)
      let good = Post(reelID: reel.id, platform: .instagram)
      try await store.add(good)
      let other = try Database(file: databaseFile(directory))
      try other.execute(
        "INSERT INTO posts (id, reel_id, platform, status) VALUES ('\(UUID())', '\(reel.id.uuidString)', 'tiktok', 'draft')"
      )
      let library = try await store.library(at: .now)
      #expect(library.reels == [reel])
      #expect(library.posts == [good])
      #expect(library.unreadable == 1)
      #expect(try other.query("SELECT id FROM posts") { $0.text(0) }.count == 2)
    }
  }

  @Test func deletingReelDeletesItsPosts() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      let reel = sampleReel()
      try await store.save(reel)
      let other = try Database(file: databaseFile(directory))
      try other.execute(
        "INSERT INTO posts (id, reel_id, platform, status) VALUES ('p', '\(reel.id.uuidString)', 'instagram', 'draft')")
      try await store.delete(reel.id)
      #expect(try await store.reels().isEmpty)
      #expect(try other.query("SELECT id FROM posts") { $0.text(0) }.isEmpty)
    }
  }

  @Test func savingAgainUpdatesTheReelAndKeepsItsPosts() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      var reel = sampleReel()
      try await store.save(reel)
      let other = try Database(file: databaseFile(directory))
      try other.execute(
        "INSERT INTO posts (id, reel_id, platform, status) VALUES ('p', '\(reel.id.uuidString)', 'instagram', 'draft')")
      reel.title = "عنوان جديد"
      try await store.save(reel)
      #expect(try await store.reels() == [reel])
      #expect(try other.query("SELECT id FROM posts") { $0.text(0) } == ["p"])
    }
  }

  @Test func quotesAreStoredAsText() async throws {
    try await withTemporaryDirectory { directory in
      let store = try ReelStore(directory: directory)
      try await store.save(sampleReel(title: "'); DROP TABLE reels;--"))
      #expect(try await store.reels().first?.title == "'); DROP TABLE reels;--")
    }
  }

  @Test func aHiddenNULDoesNotCutTheText() async throws {
    try await withTemporaryDirectory { directory in
      let reel = sampleReel(title: "A\u{0}ب")
      try await ReelStore(directory: directory).save(reel)
      #expect(try await ReelStore(directory: directory).reels() == [reel])
    }
  }

  /// Only the reels are damaged, and a post is late: reading must fail before anything is written.
  @Test func damageFoundWhileReadingLeavesTheFileUntouched() async throws {
    try await withTemporaryDirectory { directory in
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let reel = sampleReel()
      let first = try ReelStore(directory: directory)
      try await first.save(reel)
      try await first.addApproved(reel, due: now)
      let file = databaseFile(directory)
      let database = try Database(file: file)
      let page = try #require(
        try database.query("SELECT rootpage FROM sqlite_master WHERE name = 'reels'") { $0.integer(0) }.first)
      let size = try #require(try database.query("PRAGMA page_size") { $0.integer(0) }.first)
      var bytes = try Data(contentsOf: file)
      bytes[Int((page - 1) * size)] = 0  // the page's type
      try bytes.write(to: file)
      let store = try ReelStore(directory: directory)
      await #expect(throws: DatabaseError.damaged) { try await store.library(at: now.addingTimeInterval(3 * 3600)) }
      #expect(try Data(contentsOf: file) == bytes)
    }
  }

  @Test func onlyTheOwnerCanReadTheFile() async throws {
    try await withTemporaryDirectory { directory in
      _ = try ReelStore(directory: directory)
      let mode = try FileManager.default.attributesOfItem(atPath: databaseFile(directory).path)[.posixPermissions]
      #expect(mode as? Int == 0o600)
    }
  }

  @Test func anOldOpenFolderIsClosed() async throws {
    try await withTemporaryDirectory { directory in
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
      _ = try ReelStore(directory: directory)
      let mode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions]
      #expect(mode as? Int == 0o700)
    }
  }

  @Test func schemaMatchesTheSharedFile() throws {
    let shared = try String(contentsOf: repoRoot.appending(path: "shared/schema/001.sql"), encoding: .utf8)
    #expect(Schema.migrations.first == shared)
  }
}
