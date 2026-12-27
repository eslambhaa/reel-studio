#if DEBUG  // SampleVideo is not in release builds
  import AVFoundation
  import Foundation
  import Testing

  @testable import ReelStudioCore

  @Suite struct VideoConverterTests {
    private func convert(
      seconds: Double = 1, width: Int = 160, height: Int = 90, rotated: Bool = false, sound: Bool = false,
      half: Bool = false,
      _ check: (AVURLAsset, URL) async throws -> Void
    ) async throws {
      try await withTemporaryDirectory { directory in
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let (source, output) = (directory.appending(path: "in.mp4"), directory.appending(path: "out.mp4"))
        try await SampleVideo.make(
          at: source, seconds: seconds, width: width, height: height, rotated: rotated, red: 0.9, green: 0.1, blue: 0.1,
          sound: sound, half: half)
        try Data("an older result".utf8).write(to: output)
        try await VideoConverter.convert(source, to: output)
        #expect(try names(in: directory) == ["in.mp4", "out.mp4"])
        try await check(AVURLAsset(url: output), output)
      }
    }
    private func names(in directory: URL) throws -> [String] {
      try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    /// The colours of a frame at the middle and near a corner.
    private func isRed(_ asset: AVAsset) async throws -> (top: Bool, middle: Bool, corner: Bool) {
      let frame = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
      #expect(frame.width == 1080 && frame.height == 1920)
      func red(_ x: Int, _ y: Int) throws -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(
          CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(frame, in: CGRect(x: -x, y: -y, width: frame.width, height: frame.height))
        return pixel[0] > 180 && pixel[1] < 90
      }
      return (try red(540, 1800), try red(540, 960), try red(20, 20))
    }

    @Test func aWideVideoIsFittedNotCropped() async throws {
      try await convert { asset, _ in
        let red = try await isRed(asset)
        #expect(red.middle && !red.corner)
      }
    }

    /// Red in the left half as stored, which a phone's turn puts at the top.
    @Test func aPhoneVideoStaysUpright() async throws {
      try await convert(rotated: true, half: true) { asset, _ in
        let red = try await isRed(asset)
        #expect(red.top && !red.corner)
      }
    }

    @Test func theResultIsWhatInstagramTakes() async throws {
      try await convert(seconds: 2, sound: true) { asset, file in
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let format = try #require(try await video.load(.formatDescriptions).first)
        #expect(format.mediaSubType == .h264)
        #expect(format.extensions[.transferFunction] == .transferFunction(.itu_R_709_2))
        let (rate, length) = (try await video.load(.nominalFrameRate), try await asset.load(.duration).seconds)
        #expect(abs(rate - 30) < 0.5)
        #expect(abs(length - 2) < 0.1)
        let edits = try await video.load(.segments)
        #expect(edits.count == 1 && edits.first?.timeMapping.source.start == .zero)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let sound = try #require(try await tracks.first?.load(.formatDescriptions).first?.audioStreamBasicDescription)
        #expect(tracks.count == 1)
        #expect(sound.mFormatID == kAudioFormatMPEG4AAC && sound.mSampleRate == 48_000 && sound.mChannelsPerFrame == 2)
        // The index comes first, so the platform can read the file while it downloads.
        let bytes = try Data(contentsOf: file)
        let index = try #require(bytes.range(of: Data("moov".utf8)))
        let frames = try #require(bytes.range(of: Data("mdat".utf8)))
        #expect(index.lowerBound < frames.lowerBound)
      }
    }

    @Test func silentVideoStaysSilent() async throws {
      try await convert { asset, _ in
        let sound = try await asset.loadTracks(withMediaType: .audio)
        #expect(sound.isEmpty)
      }
    }

    @Test func longReelsGetFewerBitsAndASmallerPicture() {
      #expect(VideoConverter.videoBitRate(seconds: 60) == 10_000_000)
      let long = VideoConverter.videoBitRate(seconds: 900)
      #expect(Double(long + 128_000) * 1.25 * 900 / 8 <= 250_000_000 && long > 1_500_000)
      #expect(VideoConverter.size(bitRate: VideoConverter.videoBitRate(seconds: 290)).height == 1920)
      #expect(VideoConverter.size(bitRate: long).height == 1280)
    }

    /// The system ends the app when it is asked for nothing, or less.
    @Test func neverAsksForLessThanNothing() {
      for largest in [250_000_000, 20_000, 1.0] {
        #expect(VideoConverter.videoBitRate(seconds: 900, largest: largest) >= VideoConverter.fewestBits)
      }
    }

    /// Only on GitHub: noise like this crashed a whole Mac twice, when its video chip encoded it.
    /// The limits leave as many bits for each second as reels of one, five, and ten minutes get.
    @Test(
      .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"),
      arguments: [(16, 5_200_000.0), (16, 2_550_000), (16, 1_250_000), (128, 1_250_000)])
    func busyVideoIsNeverTooLarge(noise: Int, largest: Double) async throws {
      try await withTemporaryDirectory { directory in
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let (source, output) = (directory.appending(path: "in.mp4"), directory.appending(path: "out.mp4"))
        try await SampleVideo.make(at: source, seconds: 3, width: 270, height: 480, noise: noise)
        let result = await Task { try await VideoConverter.convert(source, to: output, largest: largest) }.result
        let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        print("busy seconds: noise \(noise), limit \(Int(largest)), \(size) bytes")
        if noise == 128 {
          // Nothing can make this small enough: it is refused, not sent too large.
          #expect(throws: MediaError.failed) { try result.get() }
          #expect(try names(in: directory) == ["in.mp4"])
        } else {
          try result.get()
          #expect(size > 0 && Double(size) <= largest)
        }
      }
    }

    @Test func cancellingLeavesNothing() async throws {
      try await withTemporaryDirectory { directory in
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appending(path: "in.mp4")
        try await SampleVideo.make(at: source, seconds: 60, width: 160, height: 90)
        let bytes = try Data(contentsOf: source)
        let (started, start) = AsyncStream.makeStream(of: Double.self)
        let work = Task {
          defer { start.finish() }
          try await VideoConverter.convert(source, to: directory.appending(path: "out.mp4")) { start.yield($0) }
        }
        for await _ in started { break }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(try names(in: directory) == ["in.mp4"])
        #expect(try Data(contentsOf: source) == bytes)
      }
    }

    @Test func cancelledBeforeItStartsMakesNothing() async throws {
      try await withTemporaryDirectory { directory in
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appending(path: "in.mp4")
        try await SampleVideo.make(at: source, seconds: 1, width: 160, height: 90)
        let work = Task {
          withUnsafeCurrentTask { $0?.cancel() }
          try await VideoConverter.convert(source, to: directory.appending(path: "out.mp4"))
        }
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(try names(in: directory) == ["in.mp4"])
      }
    }

    @Test func aFailureKeepsTheOldResult() async throws {
      try await withTemporaryDirectory { directory in
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let (source, output) = (directory.appending(path: "in.mp4"), directory.appending(path: "out.mp4"))
        for file in [source, output] { try Data("old".utf8).write(to: file) }
        await #expect(throws: MediaError.notAVideo) { try await VideoConverter.convert(source, to: output) }
        #expect(try Data(contentsOf: output) == Data("old".utf8))
        #expect(try names(in: directory) == ["in.mp4", "out.mp4"])
      }
    }
  }
#endif
