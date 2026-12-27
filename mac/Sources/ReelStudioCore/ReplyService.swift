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
  /// Someone called with a wrong signature. With no good one at all, the app's secret was copied wrong.
  public let badSignature: Date?
  /// How many words it answers.
  public let reels: Int

  private enum Key: String, CodingKey { case version, connected, connectedAt, username, lastCheck, lastReply, problem, reels, lastEvent, badSignature }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: Key.self)
    func date(_ key: Key) throws -> Date? {
      try values.decodeIfPresent(String.self, forKey: key).map(StoredDate.date)
    }
    version = try values.decode(Int.self, forKey: .version)
    isConnected = try values.decode(Bool.self, forKey: .connected)
    username = try values.decodeIfPresent(String.self, forKey: .username)
    (lastEvent, badSignature) = (try date(.lastEvent), try date(.badSignature))
    (lastCheck, lastReply, connectedAt) = (try date(.lastCheck), try date(.lastReply), try date(.connectedAt))
    // A newer service can have a problem this app has no name for. It is still a problem.
    problem = try values.decodeIfPresent(String.self, forKey: .problem).map { ReplyProblem(rawValue: $0) ?? .unreachable }
    reels = try values.decode(Int.self, forKey: .reels)
  }
}

/// What the user copies from Meta.
public struct InstagramKeys: Sendable {
  public var token, appSecret, appID, userID: String

  public init(token: String = "", appSecret: String = "", appID: String = "", userID: String = "") {
    (self.token, self.appSecret, self.appID, self.userID) = (token, appSecret, appID, userID)
  }

  /// Meta has two kinds of keys, each with its own address. This kind needs the two numbers too.
  public var isFacebook: Bool { trimmed(token).hasPrefix("EA") }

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
}

public enum ServiceError: Error, Equatable, Sendable {
  case offline
  /// It answers, but with an error of its own.
  case broken
  /// It was installed again with other keys.
  case wrongKey
  /// Something else answers at that address.
  case notOurs
  /// With the service's own word for why.
  case refused(String)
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

  private struct Fine: Decodable { let ok: Bool }
  private struct Refusal: Decodable { let error: String }

  private func call<Result: Decodable>(
    _ method: String, _ path: String, _ json: (any Encodable)? = nil, query: [URLQueryItem] = []
  ) async throws(ServiceError) -> Result {
    let address = url.appending(path: path).appending(queryItems: query)
    guard
      let request = try? Web.request(
        method, query.isEmpty ? url.appending(path: path) : address, headers: ["x-sync-key": syncKey], json: json)
    else { throw .notOurs }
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
    case 500...: throw .broken
    default: throw .notOurs
    }
  }
}
