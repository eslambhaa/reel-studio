import Foundation
import Testing

@testable import ReelStudioCore

@Suite struct SiteFilesTests {
  let page = URL(string: "https://files.example.com")!
  let pdf = Data("%PDF-1.4 x".utf8)

  @Test func aFileGoesUpWithItsDetailsAndGivesItsLink() async throws {
    let server = FakeHTTP { _, _ in .json(#"{"ok":true}"#) }
    let site = SiteFiles(page: page, key: "k", http: server.http)
    let file = SiteFile(id: "fabcdefghij12", title: "دليل Wan", keyword: "wan", section: .backend)
    let link = try await site.upload(pdf, as: file, showsAt: nil)
    #expect(link.absoluteString == "https://files.example.com/f/fabcdefghij12.pdf")
    let call = try #require(await server.calls.first)
    #expect(call.name == "PUT /site-files/fabcdefghij12" && call.headers["x-sync-key"] == "k" && call.body == "%PDF-1.4 x")
    let details = try #require(call.headers["x-site-file"]?.removingPercentEncoding)
    #expect(call.headers["x-site-file"]?.allSatisfy(\.isASCII) == true)
    let sent = try JSONDecoder().decode([String: String].self, from: Data(details.utf8))
    #expect(sent == ["title": "دليل Wan", "keyword": "wan", "pillar": "Backend", "published_at": "9999-12-31T00:00:00.000Z"])
  }

  @Test func theTimeAloneCanChange() async throws {
    let server = FakeHTTP { _, _ in .json(#"{"ok":true}"#) }
    try await SiteFiles(page: page, key: "k", http: server.http).show("fabcdefghij12", at: Date(timeIntervalSince1970: 1_800_000_000))
    let call = try #require(await server.calls.first)
    #expect(call.name == "PATCH /site-files/fabcdefghij12")
    #expect(try JSONDecoder().decode([String: String].self, from: Data(call.body.utf8)) == ["published_at": "2027-01-15T08:00:00.000Z"])
  }

  @Test func whatGoesWrongIsTold() async {
    func problem(_ answer: FakeHTTP.Answer) async -> SiteProblem? {
      let site = SiteFiles(page: page, key: "k", http: FakeHTTP { _, _ in answer }.http)
      do { try await site.check(); return nil } catch { return error }
    }
    #expect(await problem(.json(#"{"ok":true}"#)) == nil)
    #expect(await problem(.json("", 403)) == .badKey)
    #expect(await problem(.json("<html>", 200)) == .noAnswer)  // some other site
    #expect(await problem(.json("", 500)) == .noAnswer)
    #expect(await problem(.offline) == .noAnswer)
  }

  @Test func onlyAPDFOfTheRightSizeIsTaken() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "reelstudio-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func read(_ data: Data) throws -> Data {
      let file = folder.appending(path: "a.pdf")
      try data.write(to: file)
      return try SiteFile.read(file)
    }
    #expect(try read(pdf) == pdf)
    #expect(throws: SiteProblem.notPDF) { try read(Data("x".utf8)) }
    #expect(throws: SiteProblem.tooLarge) { try read(pdf + Data(count: 20 * 1024 * 1024)) }
    #expect(throws: SiteProblem.gone) { try SiteFile.read(folder.appending(path: "nothing.pdf")) }
  }

  @Test func aLinkIsKnownByItsPage() {
    #expect(SiteFile.id(in: URL(string: "https://files.example.com/f/fabcdefghij12.pdf")!, on: page) == "fabcdefghij12")
    #expect(SiteFile.id(in: URL(string: "https://other.com/f/fabcdefghij12.pdf")!, on: page) == nil)
    #expect(SiteFile.id(in: page, on: page) == nil)
    #expect(SiteFile.newID().wholeMatch(of: /f[a-z0-9]{12}/) != nil && SiteFile.newID() != SiteFile.newID())
  }

  /// The earliest time any of its reels goes out. A reel that waits for approval does not show its file.
  @Test func theFileShowsWithItsReel() {
    let (early, late) = (Date(timeIntervalSince1970: 1000), Date(timeIntervalSince1970: 2000))
    let id = UUID()
    func post(_ status: PostStatus, _ at: Date?, out: Date? = nil, on platform: Platform = .instagram) -> Post {
      var post = Post(reelID: id, platform: platform, status: status, scheduledAt: at, approvedAt: nil)
      post.delivery.publishedAt = out
      return post
    }
    #expect(SiteFile.showsAt([post(.awaitingApproval, early)]) == nil)
    #expect(SiteFile.showsAt([post(.scheduled, late), post(.scheduled, early)]) == early)
    #expect(SiteFile.showsAt([post(.published, late, out: early)]) == early)
    #expect(SiteFile.showsAt([post(.unknown, early)]) == early)
    #expect(SiteFile.showsAt([post(.scheduled, early, on: .tiktok), post(.scheduled, late)]) == late)
    #expect(SiteFile.showsAt([post(.failed, early)]) == nil)
  }
}
