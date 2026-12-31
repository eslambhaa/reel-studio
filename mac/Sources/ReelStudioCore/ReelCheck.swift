import Foundation

public struct VideoInfo: Equatable, Codable, Sendable {
  public let seconds: Double
  public let width: Int
  public let height: Int
  public let bytes: Int
  /// Picture, sound and speed are of the kinds Instagram and Facebook take.
  public let hasGoodFormat: Bool
  /// Something was cut off, and is still inside the file. A platform that reads the file its own way would show it.
  public let hasHiddenCut: Bool

  public init(seconds: Double, width: Int, height: Int, bytes: Int = 0, hasGoodFormat: Bool = true, hasHiddenCut: Bool = false) {
    (self.seconds, self.width, self.height) = (seconds, width, height)
    (self.bytes, self.hasGoodFormat, self.hasHiddenCut) = (bytes, hasGoodFormat, hasHiddenCut)
  }
}

/// What stands between a draft and approval. Cases for Windows too: shared/cases/reel-check.json.
/// The user's video is never changed, so whatever a platform would refuse is said here, before it is approved.
public enum ReelProblem: Hashable, CaseIterable, Sendable {
  case noVideo, tooShort
  case tooLong(Platform)
  case notVertical
  case tooLarge(Platform)
  case tooWide, badFormat, hiddenCut, badFacebookShape
  case badYouTubeTitle, badYouTubeCaption
  case captionTooLong, tooManyHashtags, tooManyMentions
  case keywordWithoutLink, linkWithoutKeyword, keywordTooLong
  case firstCommentTooLong
  case noPlatform, noTime, timePassed

  public static let allCases: [ReelProblem] =
    [.noVideo, .tooShort] + Platform.allCases.map { .tooLong($0) } + [
      .notVertical, .tooWide, .tooLarge(.instagram), .tooLarge(.facebook), .badFormat, .hiddenCut, .badFacebookShape, .badYouTubeTitle, .badYouTubeCaption, .captionTooLong, .tooManyHashtags, .tooManyMentions, .keywordWithoutLink,
      .linkWithoutKeyword, .keywordTooLong, .firstCommentTooLong,
      .noPlatform, .noTime, .timePassed,
    ]

  /// A wide video can go out, cropped or with bars. Everything else would be refused or useless. Instagram also names 25
  /// megabits a second, and no refusal: the user wants no word about it.
  public var blocks: Bool { self != .notVertical }

  /// The name in the shared cases.
  var name: String {
    switch self {
    case .tooLong(let platform): "tooLong:\(platform.rawValue)"
    case .tooLarge(let platform): "tooLarge:\(platform.rawValue)"
    default: "\(self)"
    }
  }
}

extension Platform {
  public var longestSeconds: Double {
    switch self {
    case .instagram: 15 * 60
    case .facebook: 90
    case .youtube: 3 * 60  // longer is not a Short
    case .tiktok: 30 * 60  // from a computer; the phone app takes an hour
    }
  }

  /// In bytes. Instagram's own for what comes from an app. Facebook names none: it is what the free service has room for.
  /// nil: it does not go through the service.
  public var largest: Int? {
    switch self {
    case .instagram: 300_000_000
    case .facebook: Upload.largest
    case .youtube, .tiktok: nil
    }
  }
}

extension ReelDraft {
  public static let captionLimit = 2200
  /// Instagram's, across: 2K goes out and 4K does not.
  static let widest = 1920

  /// At least 540 by 960, and from 16:9 to 9:16. Exports are often a few points off, so one in a hundred is let through.
  static func isForFacebook(_ video: VideoInfo) -> Bool {
    let (short, long) = (min(video.width, video.height), max(video.width, video.height))
    return short >= 540 && long >= 960 && Double(long) <= Double(short) * 16 / 9 * 1.01
  }

  public func problems(video: VideoInfo?, now: Date) -> [ReelProblem] {
    var found: Set<ReelProblem> = []
    if reel.isCarousel {
      // The pictures were checked when they were chosen.
    } else if let video {
      if video.seconds < 3 { found.insert(.tooShort) }
      for platform in platforms where video.seconds > platform.longestSeconds { found.insert(.tooLong(platform)) }
      if video.width >= video.height { found.insert(.notVertical) }
      if platforms.contains(.instagram), video.width > Self.widest { found.insert(.tooWide) }
      for platform in platforms { if let largest = platform.largest, video.bytes > largest { found.insert(.tooLarge(platform)) } }
      if platforms.contains(.facebook), !Self.isForFacebook(video) { found.insert(.badFacebookShape) }
      if platforms.contains(where: \.isPublishedByService) {
        if !video.hasGoodFormat { found.insert(.badFormat) }
        if video.hasHiddenCut { found.insert(.hiddenCut) }
      }
    } else {
      found.insert(.noVideo)
    }
    if platforms.contains(.youtube), YouTubeTitle.problem(reel.title) != nil { found.insert(.badYouTubeTitle) }
    let captions = platforms.isEmpty ? [reel.caption] : platforms.map(reel.caption(for:))
    if platforms.contains(.youtube), reel.caption(for: .youtube).contains(where: "<>".contains) { found.insert(.badYouTubeCaption) }
    if captions.contains(where: { $0.utf16.count > Self.captionLimit }) { found.insert(.captionTooLong) }
    if captions.contains(where: { CaptionMarks.count("#", in: $0) > 30 }) { found.insert(.tooManyHashtags) }
    if captions.contains(where: { CaptionMarks.count("@", in: $0) > 20 }) { found.insert(.tooManyMentions) }
    let hasKeyword = !(reel.replyKeyword ?? "").allSatisfy(\.isWhitespace)
    if (hasKeyword || reel.answersAll) && reel.replyLink == nil { found.insert(.keywordWithoutLink) }
    if !hasKeyword && !reel.answersAll && reel.replyLink != nil { found.insert(.linkWithoutKeyword) }
    if hasKeyword && !ReplyRule.isGood(keyword: reel.replyKeyword ?? "") { found.insert(.keywordTooLong) }
    if platforms.contains(.instagram), (reel.firstComment ?? "").utf16.count > Self.captionLimit { found.insert(.firstCommentTooLong) }
    if platforms.isEmpty { found.insert(.noPlatform) }
    if let scheduledAt { if scheduledAt <= now { found.insert(.timePassed) } } else { found.insert(.noTime) }
    return ReelProblem.allCases.filter(found.contains)
  }
}

enum CaptionMarks {
  /// Hashtags or mentions: the mark, not in the middle of a word, with a word after it.
  static func count(_ mark: Character, in caption: String) -> Int {
    func isWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }
    let text = Array(caption)
    return text.indices.count { index in
      text[index] == mark && !isWord(index > 0 ? text[index - 1] : nil)
        && isWord(index + 1 < text.count ? text[index + 1] : nil)
    }
  }
}

public enum ReplyLink {
  static let longest = 1000

  /// People paste links without https://, or with the old http://. Only web links are accepted: this one is sent to
  /// strangers. The service has the same rules: shared/cases/replies.json.
  public static func parse(_ text: String) -> URL? {
    var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.lowercased().hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
    guard !text.contains(where: \.isWhitespace),  // words after the link would become part of it
      let url = URL(string: text.contains("://") ? text : "https://\(text)"),
      url.scheme?.lowercased() == "https", url.absoluteString.count <= longest, url.user() == nil,
      let host = url.host(), host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."), !host.contains("%"),
      // The service cannot read these, and would refuse everything sent with them.
      (url.port ?? 443) <= 65535, let ending = host.split(separator: ".").last, !(ending.first?.isNumber ?? true)
    else { return nil }
    return url
  }
}

/// What people see on YouTube is the title of the reel.
public enum YouTubeTitle {
  public enum Problem: CaseIterable, Sendable { case empty, tooLong, marks }
  public static let longest = 100

  public static func problem(_ title: String) -> Problem? {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return title.isEmpty ? .empty : title.count > longest ? .tooLong : title.contains(where: "<>".contains) ? .marks : nil
  }
}
