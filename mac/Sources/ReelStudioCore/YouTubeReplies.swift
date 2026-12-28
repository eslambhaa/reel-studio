import CryptoKit
import Foundation

/// One comment on one of the channel's videos.
public struct YouTubeComment: Equatable, Sendable {
  public let id, video, author, text: String
  public let at: Date
  /// Not our own, and nobody from the channel answered it yet: not the app, not the owner, and not another tool.
  public let canAnswer: Bool
}

extension ReplyRule {
  /// The most answers in 24 hours. Each takes 50 of the 10,000 units a day that Google gives.
  public static let mostYouTubeReplies = 50

  public func answers(_ text: String) -> Bool { answersAll || Self.matches(keyword, text) }

  /// As the service does it. Shared cases in shared/cases/keywords.json.
  static func matches(_ keyword: String, _ text: String) -> Bool {
    let word = plain(keyword)
    guard !word.isEmpty else { return false }
    let pattern = "(?<![\\p{L}\\p{N}_])(?:ال)?\(NSRegularExpression.escapedPattern(for: word))(?![\\p{L}\\p{N}_])"
    return plain(text).range(of: pattern, options: .regularExpression) != nil
  }

  private static func plain(_ text: String) -> String {
    var text = text.precomposedStringWithCompatibilityMapping
    text.unicodeScalars.removeAll { (0x064B...0x065F).contains($0.value) || [0x0670, 0x0640].contains($0.value) }
    for (from, to) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ٱ", "ا"), ("ة", "ه"), ("ى", "ي")] { text = text.replacing(from, with: to) }
    return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }
}

extension ReelStore {
  private static func person(_ comment: YouTubeComment) -> String {
    SHA256.hash(data: Data("\(comment.author)|\(comment.video)".utf8)).map { String(format: "%02x", $0) }.joined()
  }

  /// Before the answer is sent, so that a crash can lose one and never send two. false: this person already has it.
  public func claimYouTubeReply(to comment: YouTubeComment, at now: Date) throws -> Bool {
    try database.transaction {
      let person = SQLValue.text(Self.person(comment))
      guard try database.query("SELECT 1 FROM youtube_replies WHERE person = ?", [person], read: { $0.integer(0) }).isEmpty else { return false }
      try database.run("INSERT INTO youtube_replies (person, at) VALUES (?, ?)", [person, .text(StoredDate.text(now))])
      return true
    }
  }

  /// It was not sent, or nobody knows. Whether it was shows under the comment the next time.
  public func releaseYouTubeReply(to comment: YouTubeComment) throws {
    try database.run("DELETE FROM youtube_replies WHERE person = ?", [.text(Self.person(comment))])
  }

  public func youTubeReplies(since: Date) throws -> Int {
    Int(try database.query("SELECT COUNT(*) FROM youtube_replies WHERE at > ?", [.text(StoredDate.text(since))]) { $0.integer(0) }.first ?? 0)
  }
}
