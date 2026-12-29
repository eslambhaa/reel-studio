import Foundation

/// The customer's own app at Meta. With it, Meta's page asks for everything at once and nothing else is copied.
public struct MetaApp: Encodable, Equatable, Sendable {
  public var appId: String
  /// nil: the service has it, from the other platform or from before.
  public var appSecret: String?
  /// Instagram's: which permissions are asked for. Facebook's go in the address.
  public var configId: String?

  public init(appId: String, appSecret: String? = nil, configId: String? = nil) {
    (self.appId, self.appSecret, self.configId) = (Self.trimmed(appId), appSecret.map(Self.trimmed), configId)
  }

  /// Meta shows a "Login URL" with both numbers in it.
  public init?(loginLink: String) {
    guard let url = URLComponents(string: Self.trimmed(loginLink)), url.scheme == "https",
      let host = url.host, host == "facebook.com" || host.hasSuffix(".facebook.com") || host == "instagram.com" || host.hasSuffix(".instagram.com")
    else { return nil }
    let number = { (name: String) in url.queryItems?.first { $0.name == name }?.value.flatMap { Self.isNumber($0) ? $0 : nil } }
    guard let app = number("client_id"), let config = number("config_id") else { return nil }
    self.init(appId: app, configId: config)
  }

  /// The number is in the address of every page of the app.
  public static func number(inAddress text: String) -> String? {
    guard let url = URL(string: trimmed(text)), url.scheme == "https", url.host() == "developers.facebook.com",
      url.pathComponents.count > 2, url.pathComponents[1] == "apps", isNumber(url.pathComponents[2])
    else { return nil }
    return url.pathComponents[2]
  }

  public static func isNumber(_ text: String) -> Bool {
    let text = trimmed(text)
    return !text.isEmpty && text.count <= 40 && text.allSatisfy { $0.isASCII && $0.isNumber }
  }

  private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// How the user's visit to Meta's page is going.
public struct MetaVisit: Decodable, Equatable, Sendable {
  public enum State: String, Decodable, Sendable { case none, waiting, choose, done, failed }
  public let place: String?
  public let state: State
  public let name: String?
  /// cancelled, no account, expired, refused, short or unreachable.
  public let error: String?
  /// When Meta gave more than one.
  public let choices: [FacebookPage]
}

extension ReplyService {
  private struct Ask: Encodable {
    let place: String
    let appId, appSecret, configId: String?
  }

  /// Whether Meta takes the two, and whether it has the address of the privacy page now.
  public func tryApp(_ app: MetaApp) async throws(ServiceError) -> Bool {
    struct Answer: Decodable { let privacy: Bool }
    let answer: Answer = try await call("PUT", "login-app", ["appId": app.appId, "appSecret": app.appSecret ?? ""])
    return answer.privacy
  }

  /// Asks Instagram for the signals again. False: it still says no.
  public func listen() async throws(ServiceError) -> Bool {
    struct Answer: Decodable { let live: Bool }
    let answer: Answer = try await call("PUT", "listen")
    return answer.live
  }

  /// Meta's page, to be opened in the browser. `app` is nil when the service knows it already.
  public func beginLogin(_ place: Platform, app: MetaApp? = nil) async throws(ServiceError) -> URL {
    struct Answer: Decodable { let url: URL }
    let ask = Ask(place: place.rawValue, appId: app?.appId, appSecret: app?.appSecret, configId: app?.configId)
    let answer: Answer = try await call("PUT", "login", ask)
    // It goes to the user's browser, so it can only be Meta's.
    guard answer.url.scheme == "https", answer.url.host() == "www.facebook.com" else { throw .notOurs }
    return answer.url
  }

  public func login() async throws(ServiceError) -> MetaVisit { try await call("GET", "login") }

  public func chooseLogin(_ id: String) async throws(ServiceError) {
    struct Fine: Decodable { let ok: Bool }
    let _: Fine = try await call("PUT", "login-choice", ["id": id])
  }

  /// The page may still be open in the browser: from now on a yes there does nothing.
  public func endLogin() async throws(ServiceError) {
    struct Fine: Decodable { let ok: Bool }
    let _: Fine = try await call("DELETE", "login-visit")
  }

  /// A service from before this has none to forget.
  public func forgetLogins() async throws(ServiceError) {
    struct Fine: Decodable { let ok: Bool }
    do { let _: Fine = try await call("DELETE", "login") } catch {
      if error != .missing { throw error }
    }
  }
}
