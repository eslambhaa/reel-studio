import Foundation

/// What was written beside a video before it came here. Only files with these very names, and nothing else is looked at.
public struct VideoFolder: Equatable, Sendable {
  /// The first line of youtube.txt.
  public var title: String?
  /// caption.txt
  public var caption: String?
  /// The rest of youtube.txt.
  public var youTubeCaption: String?
  /// cover.png or cover.jpg
  public var cover: URL?

  public init() {}

  public init(beside video: URL) {
    let folder = video.resolvingSymlinksInPath().deletingLastPathComponent()
    func text(_ name: String) -> String? {
      let file = folder.appending(path: name)
      guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 50_000,
        let text = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
      else { return nil }
      return text
    }
    caption = text("caption.txt")
    if let lines = text("youtube.txt")?.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      title = lines[0].trimmingCharacters(in: .whitespaces)
      let rest = lines.dropFirst().first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      youTubeCaption = rest.isEmpty ? nil : rest
    }
    cover = ["cover.png", "cover.jpg", "cover.jpeg"].map { folder.appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
  }
}
