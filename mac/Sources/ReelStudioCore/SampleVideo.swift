#if DEBUG
  import AVFoundation
  import VideoToolbox

  /// A short one-colour video, for tests and the demo.
  public enum SampleVideo {
    /// Encodes on the processor. macOS itself crashed twice while the Mac's video chip encoded a hard video.
    private static let withoutTheChip: [String: Bool] = [
      kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false
    ]

    /// Slow, blocking work on a thread of its own. On Swift's few shared threads it stops everything.
    private static func away(_ work: @escaping @Sendable () throws -> Void) async throws {
      try await withCheckedThrowingContinuation { done in
        DispatchQueue(label: "video", qos: .utility).async { done.resume(with: Result(catching: work)) }
      }
    }

    public static func make(
      at file: URL, seconds: Double, width: Int, height: Int, rotated: Bool = false, red: Double = 0.2,
      green: Double = 0.4, blue: Double = 0.6, sound: Bool = false, noise: Int = 0, half: Bool = false
    ) async throws {
      nonisolated(unsafe) let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
      try await away {
        try write(
          with: writer, seconds: seconds, width: width, height: height, rotated: rotated, red: red, green: green,
          blue: blue, sound: sound, noise: noise, half: half)
      }
      await writer.finishWriting()
      if let error = writer.error { throw error }
    }

    private static func write(
      with writer: AVAssetWriter, seconds: Double, width: Int, height: Int, rotated: Bool, red: Double, green: Double,
      blue: Double, sound: Bool, noise: Int, half: Bool
    ) throws {
      var settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoEncoderSpecificationKey: withoutTheChip,
      ]
      // One whole picture at the start and none after it, so a cut without encoding always hides what came before.
      var compression: [String: Any] = [AVVideoMaxKeyFrameIntervalKey: 100_000]
      if noise > 0 { compression[AVVideoAverageBitRateKey] = 60_000_000 }
      settings[AVVideoCompressionPropertiesKey] = compression
      let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
      // How phones store vertical video: a wide picture and a quarter turn.
      if rotated { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
      writer.add(input)
      let silence = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
      if sound { writer.add(silence) }
      guard writer.startWriting() else { throw writer.error ?? MediaError.failed }
      writer.startSession(atSourceTime: .zero)
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
      guard let buffer else { throw MediaError.failed }
      CVPixelBufferLockBaseAddress(buffer, [])
      let row = CVPixelBufferGetBytesPerRow(buffer)
      let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
      let pixel = [UInt8(blue * 255), UInt8(green * 255), UInt8(red * 255), 255]
      for y in 0..<height { for x in 0..<width * 4 { bytes[y * row + x] = half && x >= width * 2 ? 0 : pixel[x % 4] } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      // Noise is new in every frame.
      for time in (0..<Int(seconds * 30)).map({ Double($0) / 30 }) {
        if noise > 0 {
          CVPixelBufferLockBaseAddress(buffer, [])
          arc4random_buf(CVPixelBufferGetBaseAddress(buffer)!, row * height)
          for i in 0..<row * height { bytes[i] = UInt8(clamping: 128 + (Int(bytes[i]) - 128) * noise / 128) }
          CVPixelBufferUnlockBaseAddress(buffer, [])
        }
        while !input.isReadyForMoreMediaData {
          guard writer.status == .writing else { throw writer.error ?? MediaError.failed }
          Thread.sleep(forTimeInterval: 0.002)
        }
        adaptor.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600))
      }
      input.markAsFinished()
      if sound {
        silence.append(try quiet(seconds: seconds))
        silence.markAsFinished()
      }
      writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    private static func quiet(seconds: Double) throws -> CMSampleBuffer {
      let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
      let frames = CMItemCount(seconds * 44_100)
      var data: CMBlockBuffer?
      CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: frames * 4, blockAllocator: nil, customBlockSource: nil,
        offsetToData: 0, dataLength: frames * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &data)
      guard let data else { throw MediaError.failed }
      CMBlockBufferFillDataBytes(with: 0, blockBuffer: data, offsetIntoDestination: 0, dataLength: frames * 4)
      var sample: CMSampleBuffer?
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: nil, dataBuffer: data, formatDescription: format.formatDescription, sampleCount: frames,
        presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
      guard let sample else { throw MediaError.failed }
      return sample
    }
  }
#endif
