#if DEBUG  // SampleVideo is not in release builds
  import AVFoundation
  import CoreGraphics
  import Foundation
  import ImageIO
  import Testing
  import UniformTypeIdentifiers

  @testable import ReelStudioCore

  private func withMedia(_ body: (MediaStore, URL) async throws -> Void) async throws {
    try await withTemporaryDirectory { directory in
      let outside = directory.appending(path: "outside")
      try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
      // Real removals go to the Trash; tests must not fill it.
      try await body(MediaStore(directory: directory.appending(path: "data"), discard: deleteForGood), outside)
    }
  }
  private let deleteForGood: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }

  private func video(in folder: URL, seconds: Double = 1, width: Int = 90, height: Int = 160, rotated: Bool = false)
    async throws -> URL
  {
    let file = folder.appending(path: "video-\(UUID()).mp4")
    try await SampleVideo.make(at: file, seconds: seconds, width: width, height: height, rotated: rotated)
    return file
  }

  private func image(in folder: URL, width: Int, height: Int) throws -> URL {
    let file = folder.appending(path: "image-\(UUID()).png")
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 0.5))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let output = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(output, context.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(output))
    return file
  }

  @Suite struct MediaStoreTests {
    let id = UUID()

    @Test func aPhoneVideoIsVertical() async throws {
      try await withMedia { _, outside in
        let info = try await MediaStore.info(of: video(in: outside, seconds: 1, width: 160, height: 90, rotated: true))
        #expect(info.width == 90 && info.height == 160)
        #expect(abs(info.seconds - 1) < 0.2)
      }
    }

    /// Cut without making the video again: what was cut stays in the file, and only a note says not to play it.
    @Test func whatMetaWouldRefuseIsSeenInTheFile() async throws {
      try await withMedia { _, outside in
        let whole = try await video(in: outside, seconds: 3)
        let info = try await MediaStore.info(of: whole)
        #expect(info.hasGoodFormat && !info.hasHiddenCut)
        #expect(try Data(contentsOf: whole).count == info.bytes)
        let cut = outside.appending(path: "cut.mp4")
        let export = try #require(AVAssetExportSession(asset: AVURLAsset(url: whole), presetName: AVAssetExportPresetPassthrough))
        export.timeRange = CMTimeRange(start: CMTime(value: 3, timescale: 2), duration: CMTime(value: 1, timescale: 1))
        try await export.export(to: cut, as: .mp4)
        #expect(try await MediaStore.info(of: cut).hasHiddenCut)
      }
    }

    /// Screen recorders keep the voice and the computer's sound apart.
    @Test func twoSoundsAreNotOne() async throws {
      try await withMedia { _, outside in
        let one = outside.appending(path: "one.mp4"), two = outside.appending(path: "two.mov")
        try await SampleVideo.make(at: one, seconds: 1, width: 90, height: 160, sound: true)
        #expect(try await MediaStore.info(of: one).hasGoodFormat)
        let (asset, both) = (AVURLAsset(url: one), AVMutableComposition())
        let whole = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
        for kind in [AVMediaType.video, .audio, .audio] {
          let from = try #require(try await asset.loadTracks(withMediaType: kind).first)
          let track = try #require(both.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid))
          try track.insertTimeRange(whole, of: from, at: .zero)
        }
        let export = try #require(AVAssetExportSession(asset: both, presetName: AVAssetExportPresetPassthrough))
        try await export.export(to: two, as: .mov)
        let info = try await MediaStore.info(of: two)
        #expect(!info.hasGoodFormat && !info.hasHiddenCut)
      }
    }

    @Test func theCopySurvivesDeletingTheOriginal() async throws {
      try await withMedia { media, outside in
        let original = try await video(in: outside)
        let bytes = try Data(contentsOf: original)
        let path = try await media.addVideo(original, to: id)
        try FileManager.default.removeItem(at: original)
        #expect(!path.hasPrefix("/"))
        #expect(try Data(contentsOf: media.url(path)!) == bytes)
      }
    }

    @Test func aLinkedFileIsCopiedNotLinked() async throws {
      try await withMedia { media, outside in
        let original = try await video(in: outside)
        let link = outside.appending(path: "link.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        let copy = try #require(media.url(try await media.addVideo(link, to: id)))
        let type = try FileManager.default.attributesOfItem(atPath: copy.path)[.type] as? FileAttributeType
        #expect(type == .typeRegular)
      }
    }

    @Test func aTextFileNamedMP4IsRefused() async throws {
      try await withMedia { media, outside in
        let file = outside.appending(path: "fake.mp4")
        try Data("not a video".utf8).write(to: file)
        await #expect(throws: MediaError.notAVideo) { try await media.addVideo(file, to: id) }
        await #expect(throws: MediaError.notAnImage) { try await media.setCover(file, of: id) }
        #expect(!FileManager.default.fileExists(atPath: media.folder(of: id).path))
      }
    }

    @Test func aFailedCopyLeavesNothing() async throws {
      try await withMedia { media, outside in
        let original = try await video(in: outside)
        let root = media.folder(of: id).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        await #expect(throws: MediaError.failed) { try await media.addVideo(original, to: id) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
      }
    }

    @Test func thePictureFallsBackToTheFrame() async throws {
      try await withMedia { media, outside in
        var reel = Reel(id: id, title: "ر", videoPath: "")
        #expect(media.picture(of: reel) == nil)
        reel.videoPath = try await media.addVideo(video(in: outside), to: id)
        let frame = try #require(media.picture(of: reel))
        #expect(frame.lastPathComponent == "frame.jpg" && CGImageSourceCreateWithURL(frame as CFURL, nil) != nil)
        reel.coverPath = try await media.setCover(image(in: outside, width: 90, height: 160), of: id)
        #expect(media.picture(of: reel) == media.url(reel.coverPath!))
        try FileManager.default.removeItem(at: media.url(reel.coverPath!)!)
        #expect(media.picture(of: reel) == frame)
      }
    }

    @Test func aCoverBecomesAJPEG() async throws {
      try await withMedia { media, outside in
        let path = try await media.setCover(image(in: outside, width: 1500, height: 3000), of: id)
        let source = try #require(CGImageSourceCreateWithURL(media.url(path)! as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let cover = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(cover.width == 960 && cover.height == 1920)
        #expect(cover.colorSpace?.name == CGColorSpace.sRGB)
      }
    }

    /// The path is what tells an approved reel that its cover changed.
    @Test func aSecondCoverHasANewName() async throws {
      try await withMedia { media, outside in
        let first = try await media.setCover(image(in: outside, width: 90, height: 160), of: id)
        let second = try await media.setCover(image(in: outside, width: 90, height: 160), of: id)
        #expect(first != second && media.url(first) != nil)
        media.removeCover(first, of: id)
        #expect(!FileManager.default.fileExists(atPath: media.url(first)!.path))
        #expect(FileManager.default.fileExists(atPath: media.url(second)!.path))
      }
    }

    @Test(arguments: ["/etc/passwd", "../x", "media/../../x", "", "media", "other/x"])
    func pathsCannotLeaveTheFolder(path: String) {
      #expect(MediaStore(directory: URL(filePath: "/data")).url(path) == nil)
    }

    /// Two copies of the app would clear each other's files and overwrite each other's edits.
    @Test func onlyOneAppOpensTheFolder() async throws {
      try await withTemporaryDirectory { directory in
        var first: Library? = try Library(directory: directory, exclusive: true)
        let staged = directory.appending(path: "media/.incoming/x")
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        #expect(throws: DatabaseError.self) { try Library(directory: directory, exclusive: true) }
        #expect(FileManager.default.fileExists(atPath: staged.path))
        #expect(first != nil)
        first = nil
        _ = try Library(directory: directory, exclusive: true)
        #expect(!FileManager.default.fileExists(atPath: staged.path))
      }
    }

    @Test func aCopyCutShortIsCleanedAtLaunch() async throws {
      try await withTemporaryDirectory { directory in
        let folder = directory.appending(path: "media/\(id.uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (part, video) = (folder.appending(path: ".part-1-video.mp4"), folder.appending(path: "video.mp4"))
        for file in [part, video] { try Data("x".utf8).write(to: file) }
        _ = try Library(directory: directory)
        #expect(!FileManager.default.fileExists(atPath: part.path))
        #expect(FileManager.default.fileExists(atPath: video.path))
      }
    }

    /// A reel's folder as `addVideo` leaves it, without a real video.
    private func folder(_ id: UUID, in directory: URL, marked: Bool) throws -> URL {
      let folder = MediaStore(directory: directory).folder(of: id)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("x".utf8).write(to: folder.appending(path: "video.mp4"))
      if marked { try Data().write(to: folder.appending(path: MediaStore.unsaved)) }
      return folder
    }
    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    @Test func aVideoWhoseReelWasNeverSavedGoesToTheTrash() async throws {
      try await withTemporaryDirectory { directory in
        let store = try ReelStore(directory: directory)
        // Saved, but the app stopped before it could take the mark off.
        _ = try await store.save(ReelDraft(reel: Reel(id: id, title: "ريل", videoPath: "v"), platforms: []), at: .now)
        let saved = try folder(id, in: directory, marked: true)
        let leftover = try folder(UUID(), in: directory, marked: true)
        let trash = directory.appending(path: "trash")
        _ = try Library(directory: directory, exclusive: true) { try FileManager.default.moveItem(at: $0, to: trash) }
        #expect(!exists(leftover) && exists(trash.appending(path: "video.mp4")))
        #expect(exists(saved.appending(path: "video.mp4")))
        #expect(!exists(saved.appending(path: MediaStore.unsaved)))
      }
    }

    /// The database was lost or an old one was put back: the videos may be all that is left.
    @Test func videosOfReelsTheDatabaseLostAreNeverTouched() async throws {
      try await withTemporaryDirectory { directory in
        let lost = try folder(UUID(), in: directory, marked: false)
        let store = try ReelStore(directory: directory)
        _ = try await store.save(ReelDraft(reel: Reel(title: "بعد الضياع", videoPath: "v"), platforms: []), at: .now)
        _ = try Library(directory: directory, exclusive: true, discard: deleteForGood)
        #expect(exists(lost))
      }
    }

    @Test func nothingIsClearedWhenItIsNotSafe() async throws {
      try await withTemporaryDirectory { directory in
        let adding = try folder(UUID(), in: directory, marked: true)
        // Another copy of the app may be adding this video right now.
        _ = try Library(directory: directory, discard: deleteForGood)
        #expect(exists(adding))
        try Data("not a database".utf8).write(to: databaseFile(directory))
        #expect(throws: DatabaseError.self) {
          try Library(directory: directory, exclusive: true, discard: deleteForGood)
        }
        #expect(exists(adding))
      }
    }

    @Test func aNewVideoIsMarkedUntilItsReelIsSaved() async throws {
      try await withMedia { media, outside in
        _ = try await media.addVideo(video(in: outside), to: id)
        let mark = media.folder(of: id).appending(path: MediaStore.unsaved)
        #expect(exists(mark))
        media.keep(id)
        #expect(!exists(mark))
        _ = try await media.addVideo(video(in: outside), to: id)  // a new video for a saved reel
        #expect(!exists(mark))
      }
    }

    @Test func removingAReelRemovesOnlyItsFolder() async throws {
      try await withMedia { media, outside in
        let other = UUID()
        _ = try await media.addVideo(video(in: outside), to: id)
        let kept = try await media.addVideo(video(in: outside), to: other)
        try media.remove(id)
        try media.remove(id)  // already gone: fine
        #expect(!FileManager.default.fileExists(atPath: media.folder(of: id).path))
        #expect(FileManager.default.fileExists(atPath: media.url(kept)!.path))
      }
    }
  }
#endif
