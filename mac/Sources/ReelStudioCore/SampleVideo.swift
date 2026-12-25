#if DEBUG
  import AVFoundation

  /// A short one-colour video, for tests and the demo.
  public enum SampleVideo {
    public static func make(
      at file: URL, seconds: Double, width: Int, height: Int, rotated: Bool = false, red: Double = 0.2,
      green: Double = 0.4, blue: Double = 0.6
    ) async throws {
      let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
      let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
      // How phones store vertical video: a wide picture and a quarter turn.
      if rotated { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
      writer.add(input)
      guard writer.startWriting() else { throw writer.error ?? MediaError.failed }
      writer.startSession(atSourceTime: .zero)
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
      guard let buffer else { throw MediaError.failed }
      CVPixelBufferLockBaseAddress(buffer, [])
      let row = CVPixelBufferGetBytesPerRow(buffer)
      let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
      let pixel = [UInt8(blue * 255), UInt8(green * 255), UInt8(red * 255), 255]
      for y in 0..<height { for x in 0..<width * 4 { bytes[y * row + x] = pixel[x % 4] } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      // The first frame, and one just before the end, are enough to fill the time.
      for time in [0, max(seconds - 0.1, 0.1)] {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        adaptor.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600))
      }
      input.markAsFinished()
      writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
      await writer.finishWriting()
      if let error = writer.error { throw error }
    }
  }
#endif
