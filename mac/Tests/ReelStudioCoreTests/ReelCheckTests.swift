import Foundation
import Testing

@testable import ReelStudioCore

private struct Case: Decodable {
  let name: String
  let title: String?
  /// As it is, instead of one made from the counts.
  let writtenCaption: String?
  let seconds: Double?, width: Int?, height: Int?
  let bytes: Int?, goodFormat: Bool?, hiddenCut: Bool?
  let answersAll: Bool?, firstCommentLength: Int?
  let captionLength: Int, hashtags: Int, mentions: Int
  let keyword: String?, link: URL?
  let platforms: Set<Platform>
  let minutesFromNow: Double?
  let problems: [String]

  private enum CodingKeys: String, CodingKey {
    case name, title, seconds, width, height, bytes, goodFormat, hiddenCut, answersAll, firstCommentLength, captionLength, hashtags, mentions, keyword, link, platforms, minutesFromNow, problems
    case writtenCaption = "caption"
  }

  var caption: String {
    if let writtenCaption { return writtenCaption }
    let marks = Array(repeating: "#وسم", count: hashtags) + Array(repeating: "@user.name", count: mentions)
    let start = marks.joined(separator: " ")
    return start + String(repeating: "س", count: max(0, captionLength - start.utf16.count - 1)).prefixed(by: " ")
  }
}

extension String {
  fileprivate func prefixed(by prefix: String) -> String { isEmpty ? "" : prefix + self }
}

private func sharedCases() throws -> [Case] {
  let data = try Data(contentsOf: repoRoot.appending(path: "shared/cases/reel-check.json"))
  return try JSONDecoder().decode([Case].self, from: data)
}

@Suite struct ReelCheckTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func followsTheSharedCases() throws {
    for item in try sharedCases() {
      #expect(item.caption.utf16.count == item.captionLength, "\(item.name)")
      var reel = Reel(
        title: item.title ?? "ر", videoPath: "v", caption: item.caption, replyKeyword: item.keyword,
        replyLink: item.link)
      reel.answers = item.answersAll == true ? .any : .word
      reel.firstComment = item.firstCommentLength.map { String(repeating: "س", count: $0) }
      let draft = ReelDraft(
        reel: reel, platforms: item.platforms, scheduledAt: item.minutesFromNow.map { now.addingTimeInterval($0 * 60) })
      let video = item.seconds.map { VideoInfo(
          seconds: $0, width: item.width ?? 0, height: item.height ?? 0, bytes: item.bytes ?? 0, hasGoodFormat: item.goodFormat ?? true,
          hasHiddenCut: item.hiddenCut ?? false)
      }
      #expect(draft.problems(video: video, now: now).map(\.name) == item.problems, "\(item.name)")
    }
  }

  @Test func everyProblemHasACase() throws {
    let covered = Set(try sharedCases().flatMap(\.problems))
    #expect(covered == Set(ReelProblem.allCases.map(\.name)))
  }

  @Test func onlyWhatMayStillGoOutIsAWarning() {
    #expect(ReelProblem.allCases.filter { !$0.blocks }.map(\.name) == ["notVertical", "tooHeavy"])
  }

  @Test func marksInsideWordsAreNotCounted() {
    let caption = "mail@example.com رقم# # @ a#b #واحد @one"
    #expect(CaptionMarks.count("#", in: caption) == 1)
    #expect(CaptionMarks.count("@", in: caption) == 1)
  }

  @Test func linksAreCleaned() {
    #expect(ReplyLink.parse(" drive.google.com/file/d/1 ")?.absoluteString == "https://drive.google.com/file/d/1")
    #expect(ReplyLink.parse("http://example.com/a?b=1&c=2")?.absoluteString == "https://example.com/a?b=1&c=2")
    #expect(ReplyLink.parse("https://example.com/دليل-الإضاءة.pdf") != nil)
    for bad in [
      "", "كلام", "javascript:alert(1)", "file:///etc/passwd", "https://", "https://localhost", "a b.com", "x@y.com",
      "https://drive.google.com/file/d/1 شكرا",
    ] {
      #expect(ReplyLink.parse(bad) == nil, "\(bad)")
    }
  }

  @Test func aYouTubeTitleIsSaidToBeWrongForOneReason() {
    #expect(YouTubeTitle.problem("  ") == .empty)
    #expect(YouTubeTitle.problem(String(repeating: "ا", count: 101)) == .tooLong)
    #expect(YouTubeTitle.problem("<b>") == .marks)
    #expect(YouTubeTitle.problem(" \(String(repeating: "ا", count: 100)) ") == nil)
  }
}
