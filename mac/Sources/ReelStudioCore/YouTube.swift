import CryptoKit
import Foundation
import Network
import os

/// What the user's own Google project gave them, and the key their sign-in left us.
public struct YouTubeKeys: Codable, Equatable, Sendable {
  public var clientID, clientSecret: String
  public var refreshToken: String
  /// Its name, and its number at YouTube.
  public var channel, channelID: String
  /// What the user agreed to, as Google said it. nil: from before answers to comments were asked for.
  public var scope: String?
  public var canReply: Bool { scope?.contains(YouTube.scope) == true }

  public init(
    clientID: String, clientSecret: String, refreshToken: String = "", channel: String = "", channelID: String = ""
  ) {
    let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
    (self.clientID, self.clientSecret) = (trim(clientID), trim(clientSecret))
    (self.refreshToken, self.channel, self.channelID) = (refreshToken, channel, channelID)
  }
}

public enum YouTubeError: Error, Equatable, Sendable {
  /// The sign-in ended, or was taken back.
  case expired
  case offline
  /// The day's uploads are used up.
  case usedUp
  /// The upload or the video is not there any more.
  case missing
  /// The video is on another channel than the one connected now: this one, by name. Nothing can be said about it.
  case otherChannel(String)
  /// With Google's own short word for why.
  case refused(String)
}

/// One video on its way to YouTube.
public struct YouTubeUpload: Codable, Equatable, Sendable {
  /// The approval it is for.
  public let attempt: Int
  public let size: Int
  /// Whose it is. Only that channel can see it before its time, or take it away.
  public let channel, channelID: String
  /// Where the bytes go. Asking here says what arrived, even after it is complete.
  public var session: URL?
  /// The last piece was sent, so the video may exist whatever came back.
  public var isLastSent = false
  public var videoID: String?

  /// Without its last piece no video is made.
  public var mayHaveVideo: Bool { isLastSent || videoID != nil }

  public init(attempt: Int, size: Int, for keys: YouTubeKeys) {
    (self.attempt, self.size, self.channel, self.channelID) = (attempt, size, keys.channel, keys.channelID)
  }
}

public struct YouTube: Sendable {
  public static let piece = 8 * 1024 * 1024  // a multiple of 256 KB, as YouTube asks
  /// Good for an hour, and an upload can take longer.
  private let access: OSAllocatedUnfairLock<String>
  private let keys: YouTubeKeys
  private let http: HTTP

  // MARK: Signing in

  private struct Token: Decodable { let access_token, refresh_token, scope: String? }
  /// The one that takes a video, takes it back, and answers comments.
  static let scope = "https://www.googleapis.com/auth/youtube.force-ssl"

  /// `verifier` stays here. Only its fingerprint goes through the browser, so the code that comes back is worth nothing
  /// to anyone else on this Mac.
  public static func signInPage(clientID: String, redirect: String, state: String, verifier: String) -> URL {
    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
      .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    url.queryItems = [
      ("client_id", clientID), ("redirect_uri", redirect), ("response_type", "code"), ("scope", scope), ("state", state),
      ("code_challenge", challenge), ("code_challenge_method", "S256"), ("access_type", "offline"), ("prompt", "consent"),
    ].map { URLQueryItem(name: $0, value: $1) }
    return url.url!
  }

  /// Ends the sign-in: the code becomes a key that stays, and the channel gets its name.
  public static func finishSignIn(
    _ keys: YouTubeKeys, code: String, redirect: String, verifier: String, http: @escaping HTTP = Web.http
  ) async throws(YouTubeError) -> YouTubeKeys {
    let token = try await token(
      keys, ["grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "code_verifier": verifier], http)
    guard let refresh = token.refresh_token, let access = token.access_token else { throw .refused("no key") }
    var keys = keys
    (keys.refreshToken, keys.scope) = (refresh, token.scope)
    (keys.channel, keys.channelID) = try await YouTube(access: access, keys: keys, http: http).channel()
    return keys
  }

  private init(access: String, keys: YouTubeKeys, http: @escaping HTTP) {
    (self.access, self.keys, self.http) = (OSAllocatedUnfairLock(initialState: access), keys, http)
  }

  public init(_ keys: YouTubeKeys, http: @escaping HTTP = Web.http) async throws(YouTubeError) {
    self.init(access: try await Self.newAccess(keys, http), keys: keys, http: http)
  }

  private static func newAccess(_ keys: YouTubeKeys, _ http: HTTP) async throws(YouTubeError) -> String {
    let token = try await token(keys, ["grant_type": "refresh_token", "refresh_token": keys.refreshToken], http)
    guard let access = token.access_token else { throw .refused("no key") }
    return access
  }

  /// Once more with a new key, when the old one ran out on the way. A refusal of the new one says that the sign-in ended.
  private func signed(_ request: URLRequest, isUnfinishedFine: Bool = false) async throws(YouTubeError) -> (Data, HTTPURLResponse) {
    var request = request
    request.setValue("Bearer \(access.withLock(\.self))", forHTTPHeaderField: "Authorization")
    do { return try await Self.send(request, http, isUnfinishedFine: isUnfinishedFine) } catch {
      guard error == .expired, !keys.refreshToken.isEmpty else { throw error }
    }
    let new = try await Self.newAccess(keys, http)
    access.withLock { $0 = new }
    request.setValue("Bearer \(new)", forHTTPHeaderField: "Authorization")
    return try await Self.send(request, http, isUnfinishedFine: isUnfinishedFine)
  }

  private static func token(_ keys: YouTubeKeys, _ fields: [String: String], _ http: HTTP) async throws(YouTubeError) -> Token {
    var form = URLComponents()
    form.queryItems = fields.merging(["client_id": keys.clientID, "client_secret": keys.clientSecret]) { $1 }
      .map { URLQueryItem(name: $0, value: $1) }
    // A plus is a space in a form, and keys have them.
    let body = (form.percentEncodedQuery ?? "").replacing("+", with: "%2B")
    var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(body.utf8)
    let (data, _) = try await send(request, http)
    guard let token = try? JSONDecoder().decode(Token.self, from: data) else { throw .refused("no key") }
    return token
  }

  private func channel() async throws(YouTubeError) -> (name: String, id: String) {
    struct Page: Decodable {
      struct Item: Decodable {
        struct Snippet: Decodable { let title: String }
        let id: String
        let snippet: Snippet
      }
      let items: [Item]?
    }
    let (data, _) = try await call("GET", "channels", [("part", "snippet"), ("mine", "true")])
    guard let found = (try? JSONDecoder().decode(Page.self, from: data))?.items?.first else { throw .refused("no channel") }
    return (found.snippet.title, found.id)
  }

  /// The newest 50 videos that people can see, with their numbers as they are now.
  public func numbers(at now: Date) async throws(YouTubeError) -> AccountNumbers {
    struct Page<Item: Decodable>: Decodable { let items: [Item]? }
    struct Channel: Decodable {
      struct Details: Decodable { let relatedPlaylists: [String: String] }
      let contentDetails: Details
    }
    struct Upload: Decodable {
      struct Details: Decodable { let videoId: String }
      let contentDetails: Details
    }
    struct Seen: Decodable {
      struct Snippet: Decodable { let title, publishedAt: String }
      struct Counts: Decodable { let viewCount, likeCount, commentCount: String? }
      struct Status: Decodable { let privacyStatus: String? }
      let id: String
      let snippet: Snippet
      let statistics: Counts?
      let status: Status?
    }
    func read<Item: Decodable>(_ path: String, _ query: [(String, String)], _ type: Item.Type) async throws(YouTubeError) -> [Item] {
      let (data, _) = try await call("GET", path, query)
      guard let page = try? JSONDecoder().decode(Page<Item>.self, from: data) else { throw .refused("no numbers") }
      return page.items ?? []
    }
    var all = AccountNumbers()
    guard let list = try await read("channels", [("part", "contentDetails"), ("mine", "true")], Channel.self).first?.contentDetails.relatedPlaylists["uploads"]
    else { return all }
    let ids: [String]
    // A channel without any video answers that its list is not there.
    do { ids = try await read("playlistItems", [("part", "contentDetails"), ("playlistId", list), ("maxResults", "50")], Upload.self).map(\.contentDetails.videoId) } catch {
      if error == .missing { return all }
      throw error
    }
    guard !ids.isEmpty else { return all }
    for video in try await read("videos", [("part", "snippet,statistics,status"), ("id", ids.joined(separator: ","))], Seen.self)
    where video.status?.privacyStatus == "public" {
      guard let out = ISO8601DateFormatter().date(from: video.snippet.publishedAt) else { continue }
      all.media.append(
        AccountNumbers.Media(
          id: video.id, platform: .youtube, caption: video.snippet.title, permalink: "https://www.youtube.com/watch?v=\(video.id)", at: StoredDate.text(out)))
      var line = AccountNumbers.Line(
        day: NumberDay.name(now), media: video.id, views: video.statistics?.viewCount.flatMap { Int($0) }, comments: video.statistics?.commentCount.flatMap { Int($0) })
      line.likes = video.statistics?.likeCount.flatMap { Int($0) }
      all.numbers.append(line)
    }
    return all
  }

  // MARK: Comments

  /// The newest comments on all of the channel's videos, from the newest back to `since`. One unit of the day's 10,000 for
  /// each 100 of them.
  public func comments(since: Date) async throws(YouTubeError) -> [YouTubeComment] {
    struct Page: Decodable {
      struct Thread: Decodable {
        struct Snippet: Decodable {
          let videoId: String?
          let canReply: Bool?
          let topLevelComment: Comment
        }
        struct Replies: Decodable { let comments: [Comment]? }
        let snippet: Snippet
        let replies: Replies?
      }
      struct Comment: Decodable {
        struct Author: Decodable { let value: String }
        struct Snippet: Decodable {
          let textDisplay: String
          let authorChannelId: Author?
          let publishedAt: String
        }
        let id: String
        let snippet: Snippet
      }
      let items: [Thread]?
      let nextPageToken: String?
    }
    var found: [YouTubeComment] = []
    var next: String?
    // shortcut: at most 1,000 at a time, which matters only when more than that came while the app was closed
    for _ in 0..<10 {
      var query = [("part", "snippet,replies"), ("allThreadsRelatedToChannelId", keys.channelID), ("maxResults", "100"), ("textFormat", "plainText")]
      if let next { query.append(("pageToken", next)) }
      let (data, _) = try await call("GET", "commentThreads", query)
      guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw .refused("no comments") }
      let read = (page.items ?? []).compactMap { thread -> YouTubeComment? in
        let top = thread.snippet.topLevelComment
        guard let video = thread.snippet.videoId, let author = top.snippet.authorChannelId?.value,
          let at = try? Date(top.snippet.publishedAt, strategy: .iso8601)
        else { return nil }
        let isAnswered = thread.replies?.comments?.contains { $0.snippet.authorChannelId?.value == keys.channelID } == true
        return YouTubeComment(
          id: top.id, video: video, author: author, text: top.snippet.textDisplay, at: at,
          canAnswer: thread.snippet.canReply != false && !isAnswered && author != keys.channelID)
      }
      found += read.filter { $0.at >= since }
      next = page.nextPageToken
      if next == nil || read.contains(where: { $0.at < since }) { break }
    }
    return found
  }

  /// 50 units.
  public func answer(_ comment: String, with text: String) async throws(YouTubeError) {
    struct Body: Encodable {
      struct Snippet: Encodable { let parentId, textOriginal: String }
      let snippet: Snippet
    }
    _ = try await call("POST", "comments", [("part", "snippet")], json: Body(snippet: .init(parentId: comment, textOriginal: text)))
  }

  // MARK: Uploading

  private struct Video: Codable {
    struct Snippet: Codable { let title, description, categoryId: String }
    struct Status: Codable {
      let privacyStatus: String
      var publishAt: String?
    }
    var id: String?
    var snippet: Snippet?
    var status: Status?
  }

  /// Opens a place for the bytes. No video exists before the last one arrives. `due`: nil for right away.
  public func start(_ reel: Reel, size: Int, due: Date?) async throws(YouTubeError) -> URL {
    let video = Video(
      snippet: .init(title: reel.title, description: reel.caption(for: .youtube), categoryId: "22"),
      // Whether it is made for children is the owner's to say, so it is left to what they chose for the channel.
      status: .init(privacyStatus: due == nil ? "public" : "private", publishAt: due.map(StoredDate.text)))
    let (_, response) = try await call(
      "POST", "videos", [("uploadType", "resumable"), ("part", "snippet,status")], json: video, isUpload: true,
      headers: ["X-Upload-Content-Length": "\(size)", "X-Upload-Content-Type": "video/*"])
    guard let session = response.value(forHTTPHeaderField: "Location").flatMap(URL.init(string:)), session.scheme == "https",
      session.host()?.hasSuffix(".googleapis.com") == true
    else { throw .refused("no session") }
    return session
  }

  public enum Progress: Equatable, Sendable {
    case arrived(Int)
    case complete(String)
  }

  /// `piece`: nil only asks how much arrived.
  public func send(_ piece: Data?, at offset: Int, of size: Int, to session: URL) async throws(YouTubeError) -> Progress {
    var request = URLRequest(url: session)
    request.httpMethod = "PUT"
    request.timeoutInterval = 300
    if let piece, !piece.isEmpty {
      request.httpBody = piece
      request.setValue("bytes \(offset)-\(offset + piece.count - 1)/\(size)", forHTTPHeaderField: "Content-Range")
    } else {
      request.setValue("bytes */\(size)", forHTTPHeaderField: "Content-Range")
      request.setValue("0", forHTTPHeaderField: "Content-Length")
    }
    let (data, response) = try await signed(request, isUnfinishedFine: true)
    if response.statusCode == 308 {
      let last = response.value(forHTTPHeaderField: "Range").flatMap { $0.split(separator: "-").last }.flatMap { Int($0) }
      return .arrived(last.map { $0 + 1 } ?? 0)
    }
    guard let id = (try? JSONDecoder().decode(Video.self, from: data))?.id else { throw .refused("no video") }
    return .complete(id)
  }

  public enum State: Equatable, Sendable { case isPublic, isPrivate, missing, rejected }

  public func state(of id: String) async throws(YouTubeError) -> State {
    struct Page: Decodable {
      struct Item: Decodable {
        struct Status: Decodable { let uploadStatus, privacyStatus: String? }
        let status: Status
      }
      let items: [Item]
    }
    let (data, _) = try await call("GET", "videos", [("part", "status"), ("id", id)])
    guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw .refused("no status") }
    guard let status = page.items.first?.status else { return .missing }
    if ["rejected", "failed"].contains(status.uploadStatus) { return .rejected }
    return status.privacyStatus == "public" ? .isPublic : .isPrivate
  }

  public func delete(_ id: String) async throws(YouTubeError) {
    do { _ = try await call("DELETE", "videos", [("id", id)]) } catch {
      if error != .missing { throw error }
    }
  }

  /// Only channels with a confirmed phone may do this, so a refusal is only a missing cover.
  public func setCover(_ jpeg: Data, of id: String) async throws(YouTubeError) {
    _ = try await call(
      "POST", "thumbnails/set", [("videoId", id)], data: jpeg, isUpload: true, headers: ["Content-Type": "image/jpeg"])
  }

  private func call(
    _ method: String, _ path: String, _ query: [(String, String)], json: (any Encodable)? = nil, data: Data? = nil,
    isUpload: Bool = false, headers: [String: String] = [:]
  ) async throws(YouTubeError) -> (Data, HTTPURLResponse) {
    let url = URL(string: "https://www.googleapis.com/\(isUpload ? "upload/" : "")youtube/v3/\(path)")!
      .appending(queryItems: query.map { URLQueryItem(name: $0, value: $1) })
    guard var request = try? Web.request(method, url, headers: headers, json: json) else { throw .refused("request") }
    if let data { request.httpBody = data }
    return try await signed(request)
  }

  private static func send(_ request: URLRequest, _ http: HTTP, isUnfinishedFine: Bool = false) async throws(YouTubeError)
    -> (Data, HTTPURLResponse)
  {
    struct Refusal: Decodable {
      struct Detail: Decodable { let errors: [Reason]? }
      struct Reason: Decodable { let reason: String? }
      let word: String?
      let detail: Detail?
      init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        word = try? values.decode(String.self, forKey: .error)
        detail = try? values.decode(Detail.self, forKey: .error)
      }
      enum Key: String, CodingKey { case error }
    }
    let (data, response): (Data, HTTPURLResponse)
    do { (data, response) = try await http(request) } catch { throw .offline }
    if (200..<300).contains(response.statusCode) || (isUnfinishedFine && response.statusCode == 308) { return (data, response) }
    let refusal = try? JSONDecoder().decode(Refusal.self, from: data)
    let reason = refusal?.word ?? refusal?.detail?.errors?.first?.reason ?? "\(response.statusCode)"
    switch (response.statusCode, reason) {
    case (_, "invalid_grant"), (_, "invalid_client"), (401, _): throw .expired
    case (404, _), (410, _): throw .missing
    case (_, "quotaExceeded"), (_, "uploadLimitExceeded"), (_, "rateLimitExceeded"), (429, _): throw .usedUp
    case (500..., _): throw .offline
    default: throw .refused(reason)
    }
  }
}

/// Waits on this Mac for the browser to come back from Google with the code. Nothing outside the Mac can reach it.
public final class SignInReturn: Sendable {
  private let listener: NWListener
  public let state: String
  public let verifier: String

  public init() throws {
    let options = NWParameters.tcp
    options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: options)
    let keys = ServiceKeys()  // long and random, which is all that is needed
    (state, verifier) = (keys.sync, keys.token)
  }

  /// `open` gets the address Google has to come back to, once it answers. The same address ends the sign-in. nil: stopped,
  /// refused, or nobody came.
  public func code(within time: Duration = .seconds(300), open: @escaping @Sendable (String) -> Void) async
    -> (code: String, redirect: String)?
  {
    let codes = AsyncStream<(String, String)?>.makeStream()
    let state = state
    listener.stateUpdateHandler = { [listener] now in
      switch now {
      case .ready: if let port = listener.port { open("http://127.0.0.1:\(port.rawValue)") }
      case .failed, .cancelled: codes.continuation.finish()
      default: break
      }
    }
    listener.newConnectionHandler = { [listener] connection in
      connection.start(queue: .global())
      connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
        let line = data.flatMap { String(decoding: $0, as: UTF8.self).split(separator: "\r\n").first }.map(String.init) ?? ""
        let answer = Self.read(line, state: state)
        let words =
          answer == .refused
          ? "الدخول ما كملش. ارجع لـ Reel Studio وجرّب تاني، ووافق على كل الصلاحيات." : "تمام. ارجع لـ Reel Studio واقفل الصفحة دي."
        let page =
          answer == .notOurs
          ? "" : "<!doctype html><html dir=rtl lang=ar><meta charset=utf-8><title>Reel Studio</title><p>\(words)"
        let head = answer == .notOurs ? "404 Not Found" : "200 OK"
        let reply = "HTTP/1.1 \(head)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
        connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        switch answer {
        case .code(let code): codes.continuation.yield((code, "http://127.0.0.1:\(listener.port?.rawValue ?? 0)"))
        case .refused: codes.continuation.yield(nil)
        case .notOurs: break  // a browser asking for an icon, or someone guessing
        }
      }
    }
    listener.start(queue: .global())
    let timer = Task { [listener] in
      try await Task.sleep(for: time)
      listener.cancel()
    }
    defer {
      timer.cancel()
      listener.cancel()
    }
    for await code in codes.stream { return code }
    return nil
  }

  enum Answer: Equatable { case code(String), refused, notOurs }

  static func read(_ line: String, state: String) -> Answer {
    let parts = line.split(separator: " ")
    guard parts.count == 3, parts[0] == "GET", let url = URLComponents(string: String(parts[1])), url.path == "/" else {
      return .notOurs
    }
    let query = Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    // Another page could send the browser here with a code of its own.
    guard query["state"] == state else { return .notOurs }
    guard let code = query["code"], !code.isEmpty else { return .refused }
    return .code(code)
  }
}

extension ReelStore {
  public func youTubeUpload(of post: UUID) throws -> YouTubeUpload? {
    try database.query("SELECT value FROM youtube_uploads WHERE post_id = ?", [.text(post.uuidString)]) { $0.text(0) }
      .first?.flatMap { try? JSONDecoder().decode(YouTubeUpload.self, from: Data($0.utf8)) }
  }

  public func save(_ upload: YouTubeUpload?, of post: UUID) throws {
    guard let upload else {
      return try database.run("DELETE FROM youtube_uploads WHERE post_id = ?", [.text(post.uuidString)])
    }
    try database.run(
      "INSERT OR REPLACE INTO youtube_uploads (post_id, value) VALUES (?, ?)",
      [.text(post.uuidString), .text(String(decoding: try JSONEncoder().encode(upload), as: UTF8.self))])
  }
}
