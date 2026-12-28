import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MediaError: Error, Equatable { case notAVideo, notAnImage, badShape, noSpace, failed }

/// The app's own copy of every video and cover: what was approved stays as it was, whatever happens to the original.
/// Files are in media/<reel id>/ beside the database, and stored paths are relative to that folder's parent.
public struct MediaStore: Sendable {
  private let directory: URL
  private let discard: @Sendable (URL) throws -> Void

  /// In a new reel's folder until the reel itself is saved.
  static let unsaved = ".unsaved"
  static let toTrash: @Sendable (URL) throws -> Void = {
    try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
  }

  public init(directory: URL) { self.init(directory: directory, discard: Self.toTrash) }

  init(directory: URL, discard: @escaping @Sendable (URL) throws -> Void) {
    (self.directory, self.discard) = (directory, discard)
  }

  private var root: URL { directory.appending(path: "media") }
  func folder(of reel: UUID) -> URL { root.appending(path: reel.uuidString) }

  /// nil for a path that would leave the media folder.
  public func url(_ path: String) -> URL? {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count > 1, parts.first == "media", !parts.contains(where: { ["", ".", ".."].contains($0) }) else {
      return nil
    }
    return directory.appending(path: path)
  }

  public func isThere(_ path: String) -> Bool { url(path).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

  /// The chosen cover, else a frame of the video.
  public func picture(of reel: Reel) -> URL? {
    [reel.coverPath.flatMap(url), reel.slides.first.flatMap(url), folder(of: reel.id).appending(path: "frame.jpg")].compactMap(\.self)
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  /// The size is as seen: phones store vertical video as a turned wide one.
  public static func info(of file: URL) async throws -> VideoInfo {
    do {
      let asset = AVURLAsset(url: file)
      guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.notAVideo }
      let (size, turn) = try await track.load(.naturalSize, .preferredTransform)
      let seen = CGRect(origin: .zero, size: size).applying(turn)
      let seconds = try await asset.load(.duration).seconds
      guard try await asset.load(.isPlayable), seconds.isFinite, seconds > 0 else { throw MediaError.notAVideo }
      let bytes = try file.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
      let sounds = try await asset.loadTracks(withMediaType: .audio)
      return VideoInfo(
        seconds: seconds, width: Int(seen.width.rounded()), height: Int(seen.height.rounded()), bytes: bytes,
        hasGoodFormat: try await isForMeta(track, sounds), hasHiddenCut: try await hidesACut(track, sounds))
    } catch { throw MediaError.notAVideo }
  }

  /// H.264 or HEVC, 23 to 60 frames a second, and AAC sound: Meta's list on 2026-12-28.
  /// One sound: here all of them play together, and nobody says which one a platform would take.
  private static func isForMeta(_ picture: AVAssetTrack, _ sounds: [AVAssetTrack]) async throws -> Bool {
    let (formats, rate) = try await picture.load(.formatDescriptions, .nominalFrameRate)
    guard formats.allSatisfy({ [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC].contains($0.mediaSubType.rawValue) }),
      (23...60).contains(rate.rounded())
    else { return false }
    // Phones add the same sound again in another format, and turn that one off.
    var heard = 0
    for sound in sounds where try await sound.load(.isEnabled) {
      heard += 1
      let kinds = try await sound.load(.formatDescriptions).map(\.mediaSubType.rawValue)
      guard kinds.allSatisfy({ [kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE].contains($0) }) else { return false }
    }
    return heard < 2
  }

  /// Some apps cut a video by only noting which part to play.
  private static func hidesACut(_ picture: AVAssetTrack, _ sounds: [AVAssetTrack]) async throws -> Bool {
    for track in [picture] + sounds {
      let played = try await track.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.source)
      guard played.count == 1, let part = played.first else { return true }
      guard try await track.load(.canProvideSampleCursors), let first = track.makeSampleCursorAtFirstSampleInDecodeOrder(),
        let last = track.makeSampleCursorAtLastSampleInDecodeOrder()
      else { continue }
      // Half a second: sound and picture never end at the very same moment.
      if (part.start - first.presentationTimeStamp).seconds > 0.5 || (last.presentationTimeStamp - part.end).seconds > 0.5 { return true }
    }
    return false
  }

  /// Copies the video in, all of it or nothing, and returns the path to store.
  public func addVideo(_ file: URL, to reel: UUID) async throws -> String {
    let file = file.resolvingSymlinksInPath()  // copying a link copies only the link
    _ = try await Self.info(of: file)
    let folder = folder(of: reel)
    let isNew = !FileManager.default.fileExists(atPath: folder.path)
    // Another video has another name: files on their way are known by it.
    let name = "video\(isNew ? "" : "-\(UUID())").\(file.pathExtension.isEmpty ? "mov" : file.pathExtension.lowercased())"
    let part = folder.appending(path: ".part-\(UUID())-\(name)")
    do {
      try Self.disk {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if isNew { try Data().write(to: mark(folder)) }
        try FileManager.default.copyItem(at: file, to: part)
      }
      let frame = try await Self.firstFrame(of: part)
      try Self.writeJPEG(frame, to: folder.appending(path: "frame.jpg"))
      try Self.disk { _ = try FileManager.default.replaceItemAt(folder.appending(path: name), withItemAt: part) }
    } catch {
      try? FileManager.default.removeItem(at: isNew ? folder : part)
      throw error
    }
    return "media/\(reel.uuidString)/\(name)"
  }

  /// Every cover gets a new name, so the reel itself changes and an approval is cancelled.
  public func setCover(_ image: URL, of reel: UUID) async throws -> String {
    let options =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 1920,
      ] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(image as CFURL, nil),
      let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    else { throw MediaError.notAnImage }
    let name = "cover-\(UUID()).jpg"
    try Self.disk { try FileManager.default.createDirectory(at: folder(of: reel), withIntermediateDirectories: true) }
    try Self.writeJPEG(picture, to: folder(of: reel).appending(path: name))
    return "media/\(reel.uuidString)/\(name)"
  }

  /// A picture of a carousel. Instagram takes from 4:5 to 1.91:1.
  public func addSlide(_ image: URL, to reel: UUID) async throws -> String {
    let options =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 1440,
      ] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(image as CFURL, nil),
      let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    else { throw MediaError.notAnImage }
    let ratio = Double(picture.width) / Double(picture.height)
    guard (0.797...1.913).contains(ratio) else { throw MediaError.badShape }
    let folder = folder(of: reel)
    let isNew = !FileManager.default.fileExists(atPath: folder.path)
    try Self.disk {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      if isNew { try Data().write(to: mark(folder)) }
    }
    let name = "slide-\(UUID()).jpg"
    try Self.writeJPEG(picture, to: folder.appending(path: name))
    return "media/\(reel.uuidString)/\(name)"
  }

  /// Call after the database has the new cover. Only ever deletes a cover of this reel.
  public func removeCover(_ path: String, of reel: UUID) {
    guard path.hasPrefix("media/\(reel.uuidString)/cover-"), let file = url(path) else { return }
    try? FileManager.default.removeItem(at: file)
  }

  /// The same for a video that another one took the place of.
  public func removeVideo(_ path: String, of reel: UUID) {
    guard path.hasPrefix("media/\(reel.uuidString)/video"), let file = url(path) else { return }
    try? FileManager.default.removeItem(at: file)
  }

  /// A file that was dropped may vanish when the drop ends (Photos does this), so it is kept here until it is saved.
  public func stage(_ file: URL) throws -> URL {
    let folder = incoming.appending(path: UUID().uuidString)
    let copy = folder.appending(path: file.lastPathComponent)
    do {
      try Self.disk {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file.resolvingSymlinksInPath(), to: copy)
      }
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
    return copy
  }

  /// Only deletes what `stage` made, never the user's own file.
  public func unstage(_ file: URL) {
    let folder = file.deletingLastPathComponent()
    guard folder.deletingLastPathComponent().standardizedFileURL.path == incoming.standardizedFileURL.path else {
      return
    }
    try? FileManager.default.removeItem(at: folder)
  }

  /// At launch: dropped files whose reel was never saved, and copies that were cut short.
  func clearLeftovers() {
    let files = FileManager.default
    try? files.removeItem(at: incoming)
    for folder in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
      guard UUID(uuidString: folder.lastPathComponent) != nil else { continue }
      for file in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
      where file.lastPathComponent.hasPrefix(".part-") { try? files.removeItem(at: file) }
    }
  }

  /// Call once the reel is in the database.
  public func keep(_ reel: UUID) { try? FileManager.default.removeItem(at: mark(folder(of: reel))) }
  private func mark(_ folder: URL) -> URL { folder.appending(path: Self.unsaved) }

  /// Videos copied in just before the app stopped, so their reel was never saved. They go to the Trash.
  /// Only marked ones: any other video missing from the database may be the last thing left of a lost one.
  func discardUnsaved(knowing reels: Set<UUID>) {
    for folder in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
      guard let id = UUID(uuidString: folder.lastPathComponent),
        FileManager.default.fileExists(atPath: mark(folder).path)
      else { continue }
      if reels.contains(id) { keep(id) } else { try? discard(folder) }
    }
  }

  private var incoming: URL { root.appending(path: ".incoming") }

  /// Undoes `addVideo` when the reel itself could not be saved.
  public func undoAdding(_ reel: UUID) { try? FileManager.default.removeItem(at: folder(of: reel)) }

  /// A frame to show before the video is copied in.
  public static func preview(of file: URL) async -> CGImage? { try? await firstFrame(of: file) }

  /// Moves the reel's files to the Trash.
  public func remove(_ reel: UUID) throws {
    let folder = folder(of: reel)
    guard FileManager.default.fileExists(atPath: folder.path) else { return }
    try Self.disk { try discard(folder) }
  }

  private static func firstFrame(of file: URL) async throws -> CGImage {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 1080, height: 1080 * 16 / 9)
    do { return try await generator.image(at: .zero).image } catch { throw MediaError.notAVideo }
  }

  /// sRGB on white: Instagram takes only sRGB JPEG covers, and JPEG has no transparency.
  private static func writeJPEG(_ image: CGImage, to file: URL) throws {
    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw MediaError.failed }
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(bounds)
    context.draw(image, in: bounds)
    let data = NSMutableData()
    guard let flat = context.makeImage(),
      let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw MediaError.failed }
    CGImageDestinationAddImage(output, flat, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(output) else { throw MediaError.failed }
    try disk { try data.write(to: file, options: .atomic) }
  }

  private static func disk(_ work: () throws -> Void) throws {
    do { try work() } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
      throw MediaError.noSpace
    } catch { throw MediaError.failed }
  }
}
