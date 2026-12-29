import Foundation

public enum ReplyProblem: String, Decodable, Sendable {
  /// Instagram no longer takes the key.
  case expired
  case unreachable
  /// Instagram refuses what the service asks: a permission is missing at Meta.
  case permission
}

/// What the service says about itself.
public struct ReplyStatus: Decodable, Equatable, Sendable {
  public let version: Int
  public let isConnected: Bool
  public let username: String?
  /// The last time it looked for comments and Instagram answered.
  public let lastCheck: Date?
  /// When Instagram was connected: a new service has not looked for comments yet.
  public let connectedAt: Date?
  /// The last time a file went out.
  public let lastReply: Date?
  public let problem: ReplyProblem?
  /// The last time Instagram itself told the service something. Pressing a button reaches it only this way.
  public let lastEvent: Date?
  /// Instagram agreed to tell the service when it was connected.
  public let isSubscribed: Bool
  /// Someone called with a wrong signature. With no good one at all, the app's secret was copied wrong.
  public let badSignature: Date?
  /// The Facebook page it publishes on.
  public let facebook: String?
  public let isFacebookExpired: Bool
  /// Where it publishes now, by the platforms' own numbers.
  public let accounts: [Platform: String]
  /// What it does on YouTube. nil: it was not given the channel's key.
  public let youTube: YouTube?
  public struct YouTube: Decodable, Equatable, Sendable {
    /// Which sign-in it has.
    public let key: String
    /// on, expired, quota, offline or refused.
    public let state: String
  }
  /// What it does under the Facebook page's comments. nil: nothing.
  public let pageReplies: PageReplies?
  /// It can tell that a signal about the page is really from Meta.
  public let isPageSigned: Bool
  public struct PageReplies: Decodable, Equatable, Sendable {
    /// The last time Facebook itself told the service something. Without it no button works.
    public let heard: String?
    /// permission, messages, expired or unreachable.
    public let problem: String?
  }
  /// How many words it answers.
  public let reels: Int
  /// The customer's apps at Meta that need only the button to connect again.
  public let apps: [Platform: String]
  /// The one Instagram is on, however it was connected.
  public let instagramApp: String?

  private enum Key: String, CodingKey { case version, connected, connectedAt, username, lastCheck, lastReply, problem, reels, lastEvent, badSignature, facebook, facebookExpired, live, account, page, youtube, pageReplies, pageSigned, logins, app }
  private struct Logins: Decodable { let instagram, facebook: String? }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: Key.self)
    func date(_ key: Key) throws -> Date? {
      try values.decodeIfPresent(String.self, forKey: key).map(StoredDate.date)
    }
    version = try values.decode(Int.self, forKey: .version)
    isConnected = try values.decode(Bool.self, forKey: .connected)
    isSubscribed = try values.decodeIfPresent(Bool.self, forKey: .live) ?? true
    isFacebookExpired = try values.decodeIfPresent(Bool.self, forKey: .facebookExpired) ?? false
    facebook = try values.decodeIfPresent(String.self, forKey: .facebook)
    username = try values.decodeIfPresent(String.self, forKey: .username)
    accounts = [
      .instagram: try values.decodeIfPresent(String.self, forKey: .account),
      .facebook: try values.decodeIfPresent(String.self, forKey: .page),
    ].compactMapValues(\.self)
    (lastEvent, badSignature) = (try date(.lastEvent), try date(.badSignature))
    (lastCheck, lastReply, connectedAt) = (try date(.lastCheck), try date(.lastReply), try date(.connectedAt))
    // A newer service can have a problem this app has no name for. It is still a problem.
    problem = try values.decodeIfPresent(String.self, forKey: .problem).map { ReplyProblem(rawValue: $0) ?? .unreachable }
    youTube = try values.decodeIfPresent(YouTube.self, forKey: .youtube)
    isPageSigned = try values.decodeIfPresent(Bool.self, forKey: .pageSigned) ?? isConnected
    pageReplies = try values.decodeIfPresent(PageReplies.self, forKey: .pageReplies)
    reels = try values.decode(Int.self, forKey: .reels)
    let logins = try values.decodeIfPresent(Logins.self, forKey: .logins)
    apps = [.instagram: logins?.instagram, .facebook: logins?.facebook].compactMapValues(\.self)
    instagramApp = try values.decodeIfPresent(String.self, forKey: .app)
  }
}

/// What the user copies from Meta.
public struct InstagramKeys: Sendable {
  public var token, appSecret, appID, userID: String

  public init(token: String = "", appSecret: String = "", appID: String = "", userID: String = "") {
    (self.token, self.appSecret, self.appID, self.userID) = (token, appSecret, appID, userID)
  }

  /// Meta has two kinds of keys, each with its own address. This kind needs the two numbers too, and it is the only one
  /// an app made since late 2026 can get.
  public var isFacebook: Bool { !trimmed(token).hasPrefix("IG") }

  public var isComplete: Bool {
    let needed = [token, appSecret] + (isFacebook ? [appID, userID] : [])
    return needed.allSatisfy { !trimmed($0).isEmpty }
  }

  fileprivate var body: [String: String] {
    [
      "host": isFacebook ? "graph.facebook.com" : "graph.instagram.com", "token": trimmed(token),
      "appSecret": trimmed(appSecret), "appId": trimmed(appID), "userId": trimmed(userID),
    ]
  }

  private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// A post that is already on the account.
public struct AccountPost: Identifiable, Equatable, Decodable, Sendable {
  public let id: String
  public let caption: String
  public let permalink: String

  public init(id: String, caption: String, permalink: String) { (self.id, self.caption, self.permalink) = (id, caption, permalink) }
}

public enum ServiceError: Error, Equatable, Sendable {
  case offline
  /// It answers, but with an error of its own.
  case broken
  /// It was installed again with other keys.
  case wrongKey
  /// Nothing answers there: it was deleted.
  case missing
  /// The free space at Cloudflare, or the writes of the day, are used up.
  case full
  /// Something else answers at that address.
  case notOurs
  /// With the service's own word for why.
  case refused(String)
  /// It has something newer, or has already started.
  case conflict
}

/// Talks to the customer's own service.
public struct ReplyService: Sendable {
  private let url: URL
  private let syncKey: String
  private let http: HTTP

  public init(url: URL, syncKey: String, http: @escaping HTTP = Web.http) {
    (self.url, self.syncKey, self.http) = (url, syncKey, http)
  }

  public func status() async throws(ServiceError) -> ReplyStatus { try await call("GET", "status") }

  /// Returns the ones it refused. The others work.
  public func push(_ rules: RulesPayload) async throws(ServiceError) -> Set<UUID> {
    struct Taken: Decodable { let bad: [String] }
    let taken: Taken = try await call("PUT", "rules", rules)
    return Set(taken.bad.compactMap(UUID.init(uuidString:)))
  }

  /// So that it can answer under the channel's videos while this Mac is off. It is kept there sealed, like Meta's.
  public func connectYouTube(_ keys: YouTubeKeys) async throws(ServiceError) {
    let _: Fine = try await call("PUT", "youtube", [
      "clientId": keys.clientID, "clientSecret": keys.clientSecret, "refreshToken": keys.refreshToken, "channelId": keys.channelID, "key": keys.fingerprint,
    ])
  }

  /// A service from before YouTube does not know the address, and has nothing to forget.
  public func disconnectYouTube() async throws(ServiceError) {
    do { let _: Fine = try await call("DELETE", "youtube") } catch {
      if error != .missing { throw error }
    }
  }

  /// Deletes what the service has about a person who asked for it.
  public func forget(_ username: String) async throws(ServiceError) {
    let _: Fine = try await call("DELETE", "person", query: [URLQueryItem(name: "username", value: username)])
  }

  /// Returns the name of the account.
  public func connect(_ keys: InstagramKeys) async throws(ServiceError) -> String {
    struct Connected: Decodable { let username: String }
    let connected: Connected = try await call("PUT", "connection", keys.body)
    return connected.username
  }

  public func disconnect() async throws(ServiceError) { let _: Fine = try await call("DELETE", "connection") }

  /// The newest 50.
  public func posts() async throws(ServiceError) -> [AccountPost] {
    struct Page: Decodable { let media: [AccountPost] }
    let page: Page = try await call("GET", "media")
    return page.media
  }

  /// The page's own.
  public func pagePosts() async throws(ServiceError) -> [AccountPost] {
    struct Page: Decodable { let media: [AccountPost] }
    let page: Page = try await call("GET", "page-media")
    return page.media
  }

  public func answerOnPage() async throws(ServiceError) { let _: Fine = try await call("PUT", "page-replies", [String: String]()) }
  public func stopOnPage() async throws(ServiceError) { let _: Fine = try await call("DELETE", "page-replies") }

  /// Up to 200 lines at a time. `last` moves on even past lines this app cannot read.
  public func log(after: Int) async throws(ServiceError) -> (entries: [ReplyLogEntry], last: Int) {
    struct Row: Decodable {
      let id: Int
      let reel, username, text, result, at: String
    }
    struct Page: Decodable { let rows: [Row] }
    let page: Page = try await call("GET", "log", query: [URLQueryItem(name: "after", value: "\(after)")])
    let entries = page.rows.compactMap { row -> ReplyLogEntry? in
      guard let rule = UUID(uuidString: row.reel), let result = ReplyResult(rawValue: row.result),
        let at = try? StoredDate.date(row.at)
      else { return nil }
      return ReplyLogEntry(id: row.id, ruleID: rule, username: row.username, comment: row.text, result: result, at: at)
    }
    return (entries, page.rows.last?.id ?? after)
  }

  /// Whole days from this one on.
  public func numbers(since day: String) async throws(ServiceError) -> AccountNumbers {
    try await call("GET", "numbers", query: [URLQueryItem(name: "since", value: day)])
  }

  // MARK: Publishing

  /// Returns the name of the page.
  /// `appSecret`: only for a page on another app of Meta's than Instagram.
  public func connectFacebook(token: String, page: String, appSecret: String = "") async throws(ServiceError) -> String {
    struct Connected: Decodable { let name: String }
    let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
    let connected: Connected = try await call(
      "PUT", "facebook", ["token": trim(token), "pageId": trim(page)].merging(trim(appSecret).isEmpty ? [:] : ["appSecret": trim(appSecret)]) { $1 })
    return connected.name
  }

  public func disconnectFacebook() async throws(ServiceError) { let _: Fine = try await call("DELETE", "facebook") }

  /// What it has, and what came of it.
  public func orders() async throws(ServiceError) -> (store: String, posts: [RemotePost]) {
    struct Page: Decodable {
      let store: String
      let posts: [RemotePost]
    }
    let page: Page = try await call("GET", "posts")
    return (page.store, page.posts)
  }

  public func deliver(_ id: UUID, _ order: PostOrder) async throws(ServiceError) {
    let _: Fine = try await call("PUT", "posts/\(id.uuidString)", order)
  }

  /// Returning means it will not go out. `sure`: also when nobody knew whether it went out, and the user looked.
  /// `keep`: its files stay for the next order. Returns whether they did: a service before 7 throws them away.
  @discardableResult
  public func cancel(_ id: UUID, attempt: Int, sure: Bool = false, keep: Bool = false) async throws(ServiceError) -> Bool {
    struct Cancelled: Decodable { let kept: Bool? }
    let query = [URLQueryItem(name: "attempt", value: "\(attempt)")] + (sure ? [URLQueryItem(name: "sure", value: "1")] : [])
      + (keep ? [URLQueryItem(name: "keep", value: "1")] : [])
    let answer: Cancelled = try await call("DELETE", "posts/\(id.uuidString)", query: query)
    return answer.kept ?? false
  }

  public func put(_ piece: Data, _ number: Int, of file: String, until: Date) async throws(ServiceError) {
    let _: Fine = try await call("PUT", "files/\(file)/\(number)", data: piece, until: until)
  }

  /// The last step: before it, the file does not exist for anyone.
  public func finish(_ file: String, size: Int, type: String, until: Date) async throws(ServiceError) {
    struct Meta: Encodable {
      let size, piece: Int
      let type: String
    }
    let meta = try? JSONEncoder().encode(Meta(size: size, piece: Upload.piece, type: type))
    let _: Fine = try await call("PUT", "files/\(file)/meta", data: meta ?? Data(), until: until)
  }

  /// `pieces`: for a file that was never finished, which the service does not know the size of.
  public func drop(_ file: String, pieces: Int) async throws(ServiceError) {
    let _: Fine = try await call("DELETE", "files/\(file)", query: [URLQueryItem(name: "pieces", value: "\(pieces)")])
  }

  private struct Fine: Decodable { let ok: Bool }
  private struct Refusal: Decodable { let error: String }

  func call<Result: Decodable>(
    _ method: String, _ path: String, _ json: (any Encodable)? = nil, query: [URLQueryItem] = [],
    data body: Data? = nil, until: Date? = nil
  ) async throws(ServiceError) -> Result {
    let address = url.appending(path: path).appending(queryItems: query)
    guard
      var request = try? Web.request(
        method, query.isEmpty ? url.appending(path: path) : address, headers: ["x-sync-key": syncKey], json: json)
    else { throw .notOurs }
    if let body {
      request.httpBody = body
      request.timeoutInterval = 180  // two megabytes on a slow line
    }
    if let until { request.setValue("\(Int(until.timeIntervalSince1970))", forHTTPHeaderField: "x-until") }
    let (data, response): (Data, HTTPURLResponse)
    do { (data, response) = try await http(request) } catch { throw .offline }
    switch response.statusCode {
    case 200:
      guard let result = try? JSONDecoder().decode(Result.self, from: data) else { throw .notOurs }
      return result
    case 400:
      guard let refusal = try? JSONDecoder().decode(Refusal.self, from: data) else { throw .notOurs }
      throw .refused(refusal.error)
    case 403: throw .wrongKey
    case 404: throw .missing
    case 409: throw .conflict
    case 507: throw .full
    case 500...: throw .broken
    default: throw .notOurs
    }
  }
}
