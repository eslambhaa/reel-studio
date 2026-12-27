import Foundation

/// What has to work before the first reel. A step is over when the app itself has seen it work.
public enum SetupStep: String, CaseIterable, Codable, Sendable { case account, service, instagram, test }

public struct SetupProgress: Codable, Equatable, Sendable {
  /// Once over, a step stays over. What breaks later is for the health check, not for starting again.
  public private(set) var done: Set<SetupStep> = []

  public init() {}

  /// The first one that is not over. nil: all are.
  public var current: SetupStep? { SetupStep.allCases.first { !done.contains($0) } }
  public var number: Int { current.flatMap(SetupStep.allCases.firstIndex).map { $0 + 1 } ?? SetupStep.allCases.count }

  /// What is seen to work. A later step cannot be reached without the ones before it.
  public mutating func see(_ step: SetupStep) {
    for earlier in SetupStep.allCases {
      done.insert(earlier)
      if earlier == step { break }
    }
  }
}

extension ReelStore {
  /// None saved is a new start. One that cannot be read throws.
  public func setup() throws -> SetupProgress { try setting(.setup, as: SetupProgress.self) ?? SetupProgress() }
}

/// A small file on the web: the newest version, and where the videos are. It can change without a new app.
public struct Feed: Equatable, Sendable {
  public let version: String?
  public let download: URL?
  /// The day the newest version was made: whether it is covered by what a customer bought.
  public let built: Date?
  /// Where the older versions are.
  public let older: URL?
  public let videos: [SetupStep: URL]

  private struct File: Decodable {
    let version, download, built, older: String?
    let videos: [String: String]?
  }

  /// nil when it is not what it should be. An address that is not https is left out, and so is an app that is not on
  /// the file's own host: whoever gets to change this file must not be able to hand customers another app.
  public init?(_ data: Data, from host: String) {
    guard data.count < 100_000, let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
    func safe(_ text: String?) -> URL? {
      text.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host()?.isEmpty == false ? $0 : nil }
    }
    version = file.version.flatMap { Self.parts($0) == nil ? nil : $0 }
    func ours(_ text: String?) -> URL? { safe(text).flatMap { $0.host()?.lowercased() == host.lowercased() ? $0 : nil } }
    (download, older) = (ours(file.download), ours(file.older))
    built = file.built.flatMap(NumberDay.date)
    var videos: [SetupStep: URL] = [:]
    for (name, address) in file.videos ?? [:] {
      if let step = SetupStep(rawValue: name), let url = safe(address) { videos[step] = url }
    }
    self.videos = videos
  }

  /// Where to get a version newer than this one. `paidUntil`: none that was made later, because it would not open.
  public func update(from current: String, paidUntil: Date? = nil) -> (version: String, download: URL)? {
    if let paidUntil { guard let built, built <= paidUntil else { return nil } }
    guard let version, let download, let new = Self.parts(version), let old = Self.parts(current) else { return nil }
    let length = max(new.count, old.count)
    let padded = { (parts: [Int]) in parts + Array(repeating: 0, count: length - parts.count) }
    return padded(old).lexicographicallyPrecedes(padded(new)) ? (version, download) : nil
  }

  private static func parts(_ version: String) -> [Int]? {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    return parts.isEmpty || parts.contains { $0 == nil } ? nil : parts.compactMap(\.self)
  }

  public static func read(_ url: URL, http: HTTP = Web.http) async -> Feed? {
    guard let (data, response) = try? await http(URLRequest(url: url)), response.statusCode == 200 else { return nil }
    return Feed(data, from: url.host() ?? "")
  }
}

/// What a person asking for help can send. Only counts and states: no keys, names, words, links or addresses.
public struct ProblemReport: Sendable {
  public let text: String

  public init(
    version: String, system: String, setup: SetupProgress, states: [(String, String)], entries: [ReelEntry],
    replies: [ReplyLogEntry], now: Date
  ) {
    let posts = entries.flatMap(\.posts)
    func counts<T: Hashable>(_ values: [T], _ name: (T) -> String) -> String {
      let all = Dictionary(grouping: values, by: \.self).map { "\(name($0)) \($1.count)" }.sorted()
      return all.isEmpty ? "-" : all.joined(separator: ", ")
    }
    let recent = replies.filter { now.timeIntervalSince($0.at) < 7 * 86400 }
    // The service's own short words and Meta's numbers. Anything else could hold what someone wrote.
    let failures = posts.compactMap { post in
      post.delivery.failure.map { "\(post.platform.rawValue) \($0.count < 24 && !$0.contains("/") ? $0 : "?")" }
    }
    var lines = [
      "Reel Studio \(version)", "macOS \(system)", "Setup: \(setup.current?.rawValue ?? "done")",
      "Reels: \(entries.count)", "Posts: \(counts(posts.map(\.status), \.rawValue))", "Failures: \(counts(failures) { $0 })",
      "Replies in 7 days: \(counts(recent.map(\.result), \.rawValue))",
    ]
    lines += states.map { "\($0.0): \($0.1)" }
    text = lines.joined(separator: "\n")
  }
}
