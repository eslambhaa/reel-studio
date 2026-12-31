import Foundation

/// One request. Tests answer it themselves.
public typealias HTTP = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

public enum Web {
  /// Keeps nothing on disk: requests carry keys.
  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 30
    return URLSession(configuration: configuration)
  }()

  public static let http: HTTP = { request in
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, response)
  }

  /// For a key in a header of its own, which would go along to wherever a redirect points.
  public static let httpWithoutRedirects: HTTP = { request in
    let (data, response) = try await session.data(for: request, delegate: StaysPut())
    guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, response)
  }

  private final class StaysPut: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest) async -> URLRequest? { nil }
  }

  static func request(_ method: String, _ url: URL, headers: [String: String], json: (any Encodable)? = nil) throws
    -> URLRequest
  {
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.allHTTPHeaderFields = headers
    if let json {
      request.httpBody = try JSONEncoder().encode(json)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return request
  }
}

/// What the customer's service is locked with. Made once and kept in the Keychain: with other keys, the service cannot
/// read the account it was connected to.
public struct ServiceKeys: Codable, Equatable, Sendable {
  /// The app shows it to the service.
  public let sync: String
  /// The service locks Instagram's key with it.
  public let token: String
  /// The user gives it to Meta, and Meta shows it to the service.
  public let verify: String

  init(sync: String, token: String, verify: String) { (self.sync, self.token, self.verify) = (sync, token, verify) }

  public init() {
    func key() -> String {
      var random = SystemRandomNumberGenerator()
      return (0..<4).map { _ in String(format: "%016llx", random.next() as UInt64) }.joined()
    }
    self.init(sync: key(), token: key(), verify: key())
  }
}

public enum InstallError: Error, Equatable, Sendable {
  case badKey, missingPermission, noAccount, severalAccounts, offline
  /// The step, the status, and Cloudflare's number for the reason. Never its words: they may name the account.
  case refused(String)
  /// Installed, but its address does not answer yet. Trying again is enough.
  case notReady
  /// The service on the account used before could not be stopped, and two would answer and publish twice.
  case oldServiceStillOn
}

/// Puts the service on the customer's Cloudflare account. Every step can run again, so stopping halfway does no harm.
public struct Cloudflare: Sendable {
  static let name = "reel-studio"
  private let token: String
  private let http: HTTP
  private let pause: @Sendable () async throws -> Void

  public init(
    token: String, http: @escaping HTTP = Web.http,
    pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(4)) }
  ) {
    self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    (self.http, self.pause) = (http, pause)
  }

  private struct Named: Decodable {
    var id, uuid, name, subdomain, title: String?
  }
  private struct Problems: Decodable {
    struct Problem: Decodable { let code: Int }
    let errors: [Problem]
  }
  private struct Reply<Result: Decodable>: Decodable { let result: Result? }

  /// Returns the service's address, once it answers.
  public func install(script: Data, keys: ServiceKeys) async throws(InstallError) -> URL {
    let accounts: [Named]
    do { accounts = try await call("GET", "?per_page=5") ?? [] } catch .missingPermission { throw .badKey }
    guard let account = accounts.first?.id else { throw .noAccount }
    guard accounts.count == 1 else { throw .severalAccounts }

    let databases: [Named] = try await call("GET", "/\(account)/d1/database?name=\(Self.name)") ?? []
    var database = databases.first { $0.name == Self.name }?.uuid
    if database == nil {
      let new: Named? = try await call("POST", "/\(account)/d1/database", ["name": Self.name])
      database = new?.uuid
    }
    guard let database else { throw .refused("d1/database empty") }

    // Videos wait here until they are out.
    let spaces: [Named] = try await call("GET", "/\(account)/storage/kv/namespaces?per_page=100") ?? []
    var space = spaces.first { $0.title == Self.name }?.id
    if space == nil {
      let new: Named? = try await call("POST", "/\(account)/storage/kv/namespaces", ["title": Self.name])
      space = new?.id
    }
    guard let space else { throw .refused("storage/kv/namespaces empty") }

    let current: Named? = try await call("GET", "/\(account)/workers/subdomain", missingIsNil: true)
    var subdomain = current?.subdomain ?? ""
    if subdomain.isEmpty {
      // A new account has none, and the service cannot have an address without it. Nobody types it, so it only has to
      // be free.
      subdomain = "reels-\(keys.verify.prefix(10))"
      let _: Named? = try await call("PUT", "/\(account)/workers/subdomain", ["subdomain": subdomain])
    }

    guard let url = URL(string: "https://\(Self.name).\(subdomain).workers.dev") else { throw .refused("workers/subdomain name") }
    let place = "/\(account)/workers/scripts/\(Self.name)"
    try await upload(
      script, to: place,
      bindings: [
        .init(type: "d1", name: "DB", id: database), .init(type: "kv_namespace", name: "VIDEOS", namespace_id: space),
        .init(type: "plain_text", name: "ADDRESS", text: url.absoluteString),
        .init(type: "secret_text", name: "SYNC_KEY", text: keys.sync),
        .init(type: "secret_text", name: "TOKEN_KEY", text: keys.token),
        .init(type: "secret_text", name: "VERIFY_TOKEN", text: keys.verify),
      ])
    let _: Ignored? = try await call("PUT", "\(place)/schedules", [["cron": "* * * * *"]])
    let _: Ignored? = try await call("POST", "\(place)/subdomain", ["enabled": true])

    let service = ReplyService(url: url, syncKey: keys.sync, http: http)
    for attempt in 0..<20 {  // a new address takes a while to work everywhere
      if attempt > 0 { do { try await pause() } catch { throw .notReady } }
      if (try? await service.status()) != nil { return url }
    }
    throw .notReady
  }

  private struct Ignored: Decodable { init(from decoder: any Decoder) {} }

  private struct Metadata: Encodable {
    struct Binding: Encodable {
      let type, name: String
      var id, namespace_id, text: String?
    }
    let main_module = "worker.js"
    let compatibility_date = "2026-12-01"
    /// What the service says about its own failures, kept by Cloudflare. Without the requests: an address can hold a key.
    struct Observability: Encodable {
      struct Logs: Encodable { let enabled = true, invocation_logs = false }
      let enabled = true, logs = Logs()
    }
    let observability = Observability()
    let bindings: [Binding]
  }

  private func upload(_ script: Data, to place: String, bindings: [Metadata.Binding]) async throws(InstallError) {
    let metadata = Metadata(bindings: bindings)
    let boundary = "reel-studio-\(UUID().uuidString)"
    var body = Data()
    func part(_ name: String, _ type: String, _ data: Data) {
      body += Data(
        "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n"
          .utf8)
      body += data + Data("\r\n".utf8)
    }
    guard let json = try? JSONEncoder().encode(metadata) else { throw .refused("metadata") }
    part("metadata", "application/json", json)
    part("worker.js", "application/javascript+module", script)
    body += Data("--\(boundary)--\r\n".utf8)
    let _: Ignored? = try await call("PUT", place, form: (body, boundary))
  }

  /// nil: Cloudflare answered without a result.
  private func call<Result: Decodable>(
    _ method: String, _ path: String, _ json: (any Encodable)? = nil, form: (Data, String)? = nil,
    missingIsNil: Bool = false
  ) async throws(InstallError) -> Result? {
    guard let url = URL(string: "https://api.cloudflare.com/client/v4/accounts\(path)"),
      var request = try? Web.request(method, url, headers: ["Authorization": "Bearer \(token)"], json: json)
    else { throw .refused("request") }
    if let form {
      request.httpBody = form.0
      request.setValue("multipart/form-data; boundary=\(form.1)", forHTTPHeaderField: "Content-Type")
      request.timeoutInterval = 60
    }
    let (data, response): (Data, HTTPURLResponse)
    do { (data, response) = try await http(request) } catch { throw .offline }
    switch response.statusCode {
    case 200..<300: return (try? JSONDecoder().decode(Reply<Result>.self, from: data))?.result
    case 404 where missingIsNil: return nil
    // The first question is only "whose key is this", so a refusal there is about the key itself.
    case 400 where path.hasPrefix("?"): throw .badKey
    case 401, 403: throw .missingPermission
    default:
      let step = path.prefix { $0 != "?" }.split(separator: "/").dropFirst().joined(separator: "/")
      let codes = (try? JSONDecoder().decode(Problems.self, from: data))?.errors.map { " \($0.code)" } ?? []
      throw .refused("\(step.isEmpty ? "accounts" : step) \(response.statusCode)\(codes.joined())")
    }
  }
}
