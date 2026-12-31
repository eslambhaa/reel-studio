import Foundation

public enum SiteProblem: Error, Equatable { case notPDF, tooLarge, gone, noKey, badKey, notThere, noAnswer }

/// One PDF on the owner's own page of files.
public struct SiteFile: Sendable, Equatable {
  public enum Section: String, CaseIterable, Sendable { case ai = "AI", backend = "Backend", frontend = "Frontend" }
  static let largest = 20 * 1024 * 1024

  /// Made once, when the file is chosen: sending it again is the same file.
  public let id: String
  public var title: String
  public var keyword: String
  public var section: Section

  public init(id: String = Self.newID(), title: String, keyword: String = "", section: Section = .ai) {
    (self.id, self.title, self.keyword, self.section) = (id, title, keyword, section)
  }

  public static func newID() -> String {
    "f" + String((0..<12).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
  }

  public static func read(_ file: URL) throws(SiteProblem) -> Data {
    guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw .gone }
    guard size <= largest else { throw .tooLarge }
    guard let data = try? Data(contentsOf: file) else { throw .gone }
    guard data.starts(with: Data("%PDF-".utf8)) else { throw .notPDF }
    return data
  }

  /// nil: a link to something else.
  public static func id(in link: URL, on page: URL) -> String? {
    guard link.host() == page.host(), let match = link.path().wholeMatch(of: /\/f\/(f[a-z0-9]{12})\.pdf/) else { return nil }
    return String(match.1)
  }

  /// With the first of its posts. nil: none is approved, so the page does not show it yet.
  public static func showsAt(_ posts: [Post]) -> Date? {
    posts.compactMap { post in
      switch post.status {
      case .published: post.delivery.publishedAt ?? post.scheduledAt
      // TikTok's is posted by hand, whenever that is.
      case .scheduled: post.platform == .tiktok ? nil : post.scheduledAt
      // Sent, and most likely out.
      case .publishing, .unknown: post.scheduledAt
      default: nil
      }
    }.min()
  }
}

/// The owner's page of files. Its service keeps the files and the list.
public struct SiteFiles: Sendable {
  let page: URL
  let key: String
  let http: HTTP

  public init(page: URL, key: String, http: @escaping HTTP = Web.httpWithoutRedirects) { (self.page, self.key, self.http) = (page, key, http) }

  public func check() async throws(SiteProblem) { try await call("GET", "site-files") }

  /// The link works at once. The page shows the file from `showsAt` on.
  public func upload(_ pdf: Data, as file: SiteFile, showsAt: Date?) async throws(SiteProblem) -> URL {
    let details = ["title": file.title, "keyword": file.keyword, "pillar": file.section.rawValue, "published_at": Self.time(showsAt)]
    guard let json = try? JSONEncoder().encode(details),
      let header = String(decoding: json, as: UTF8.self).addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    else { throw .noAnswer }
    try await call("PUT", "site-files/\(file.id)", headers: ["x-site-file": header, "Content-Type": "application/pdf"], body: pdf)
    return page.appending(path: "f/\(file.id).pdf")
  }

  public func show(_ id: String, at date: Date?) async throws(SiteProblem) {
    try await call("PATCH", "site-files/\(id)", body: try? JSONEncoder().encode(["published_at": Self.time(date)]))
  }

  static func time(_ date: Date?) -> String {
    date.map { $0.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) } ?? "9999-12-31T00:00:00.000Z"
  }

  private func call(_ method: String, _ path: String, headers: [String: String] = [:], body: Data? = nil) async throws(SiteProblem) {
    var request = URLRequest(url: page.appending(path: path))
    request.httpMethod = method
    request.allHTTPHeaderFields = headers.merging(["x-sync-key": key]) { $1 }
    request.httpBody = body
    struct Answer: Decodable { let ok: Bool }
    guard let (data, response) = try? await http(request) else { throw .noAnswer }
    guard response.statusCode != 403 else { throw .badKey }
    guard response.statusCode != 404 else { throw .notThere }
    guard response.statusCode == 200, (try? JSONDecoder().decode(Answer.self, from: data))?.ok == true else { throw .noAnswer }
  }
}
