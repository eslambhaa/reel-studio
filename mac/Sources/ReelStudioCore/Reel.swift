import Foundation

/// A new platform needs a new schema version: see shared/schema/002.sql.
public enum Platform: String, CaseIterable, Codable, Sendable { case instagram, facebook, youtube, tiktok }

public struct Reel: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var title: String
  public var videoPath: String
  public var coverPath: String?
  public var caption: String
  /// Where one platform says something else.
  public var captions: [Platform: String] = [:]
  /// Pictures in order, instead of a video. Instagram only.
  public var slides: [String] = []
  public var isCarousel: Bool { !slides.isEmpty }
  public static let slideCount = 2...10
  public var replyKeyword: String?
  public var replyLink: URL?
  public var followersOnly: Bool
  /// Any comment brings the file, and not only the word.
  public var answersAll = false
  /// Written under it on Instagram once it is out.
  public var firstComment: String?
  /// It goes out on Instagram as a story too.
  public var sharesStory = false
  public let createdAt: Date

  public init(
    id: UUID = UUID(), title: String, videoPath: String, coverPath: String? = nil, caption: String = "",
    replyKeyword: String? = nil, replyLink: URL? = nil, followersOnly: Bool = true, createdAt: Date = .now
  ) {
    self.id = id
    self.title = title
    self.videoPath = videoPath
    self.coverPath = coverPath
    self.caption = caption
    self.replyKeyword = replyKeyword
    self.replyLink = replyLink
    self.followersOnly = followersOnly
    self.createdAt = createdAt.wholeMilliseconds
  }
}

extension Reel {
  /// An older service would leave something of it out, and say nothing.
  public func neededService(on platforms: Set<Platform>) -> Int {
    if platforms.contains(.instagram), firstComment != nil || sharesStory || answersAll { return 8 }
    return isCarousel ? 5 : 0
  }

  public func caption(for platform: Platform) -> String {
    captions[platform].flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 } ?? caption
  }
}

extension Date {
  /// The database keeps milliseconds, so values are rounded before they are compared.
  var wholeMilliseconds: Date {
    Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000)
  }
}
