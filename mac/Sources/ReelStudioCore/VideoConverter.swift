import AVFoundation
import VideoToolbox

/// Makes any video into what Instagram and Facebook take: 1080×1920 at 30 frames, H.264 in ordinary colours, AAC sound,
/// and small enough. The whole picture is kept, with black around it when its shape differs.
public enum VideoConverter {
  private static let size = CGSize(width: 1080, height: 1920)
  /// Encodes on the processor. macOS itself crashed twice while the Mac's video chip encoded a hard video.
  static let withoutTheChip: [String: Bool] = [
    kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false
  ]
  private static let soundRate = 128_000
  /// Meta's limit is 300 MB.
  private static let largest = 250_000_000.0

  /// 5% is left for the file's own index.
  static func videoBitRate(seconds: Double) -> Int { min(10_000_000, Int(largest * 8 * 0.95 / seconds) - soundRate) }

  /// `output` appears only when it is complete. The original is never touched.
  public static func convert(
    _ file: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
  ) async throws {
    _ = try await MediaStore.info(of: file)
    // A folder of its own: the system's writer leaves a file of its own beside the video.
    let folder = output.deletingLastPathComponent().appending(path: ".part-\(UUID())")
    let part = folder.appending(path: "video.mp4")
    defer { try? FileManager.default.removeItem(at: folder) }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try await write(AVURLAsset(url: file), to: part, progress: progress)
      _ = try FileManager.default.replaceItemAt(output, withItemAt: part)
    } catch let error as CancellationError {
      throw error
    } catch {
      throw isFullDisk(error) ? MediaError.noSpace : MediaError.failed
    }
  }

  private static func isFullDisk(_ error: any Error) -> Bool {
    (error as? AVError)?.code == .diskFull || (error as? CocoaError)?.code == .fileWriteOutOfSpace
  }

  private static func write(_ asset: AVAsset, to file: URL, progress: @escaping @Sendable (Double) -> Void)
    async throws
  {
    guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.notAVideo }
    // Only the first: phones add a second track with the same sound in a format few players know.
    let sound = try await asset.loadTracks(withMediaType: .audio).first
    let duration = try await asset.load(.duration)
    let reader = try AVAssetReader(asset: asset)
    let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true

    let frames = AVAssetReaderVideoCompositionOutput(
      videoTracks: [video],
      videoSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      ])
    frames.videoComposition = try await fitting(video, duration: duration)
    let picture = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        AVVideoEncoderSpecificationKey: withoutTheChip,
        AVVideoColorPropertiesKey: [
          AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
          AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
          AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: videoBitRate(seconds: duration.seconds),
          AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
          AVVideoMaxKeyFrameIntervalKey: 60,
          AVVideoAllowFrameReorderingKey: false,  // every group of frames stands alone, as Meta asks
        ] as [String: Any],
      ])
    var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(frames, picture)]
    if let sound {
      let pcm: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ]
      let aac: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: soundRate,
      ]
      pairs.append(
        (
          AVAssetReaderTrackOutput(track: sound, outputSettings: pcm),
          AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
        ))
    }
    for (output, input) in pairs {
      output.alwaysCopiesSampleData = false
      input.expectsMediaDataInRealTime = false
      guard reader.canAdd(output), writer.canAdd(input) else { throw MediaError.failed }
      reader.add(output)
      writer.add(input)
    }
    guard reader.startReading() else { throw reader.error ?? MediaError.failed }
    guard writer.startWriting() else { throw writer.error ?? MediaError.failed }
    writer.startSession(atSourceTime: .zero)
    do {
      // Both at once: the writer waits for one when the other is behind.
      try await withThrowingTaskGroup(of: Void.self) { group in
        for (output, input) in pairs {
          let pump = Pump(output: output, input: input, writer: writer)
          if input === picture {
            group.addTask { try await pump.runEvenly(until: duration, progress) }
          } else {
            group.addTask { try await pump.run() }
          }
        }
        try await group.waitForAll()
      }
      guard reader.status == .completed else { throw reader.error ?? MediaError.failed }
    } catch {
      reader.cancelReading()
      writer.cancelWriting()
      throw error
    }
    writer.endSession(atSourceTime: duration)
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? MediaError.failed }
  }

  /// Turned as it is seen, as large as fits, and in the middle.
  private static func fitting(_ video: AVAssetTrack, duration: CMTime) async throws -> AVVideoComposition {
    let (natural, turn) = try await video.load(.naturalSize, .preferredTransform)
    let seen = CGRect(origin: .zero, size: natural).applying(turn)
    let scale = min(size.width / seen.width, size.height / seen.height)
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
    layer.setTransform(
      turn.concatenating(CGAffineTransform(translationX: -seen.minX, y: -seen.minY))
        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        .concatenating(
          CGAffineTransform(
            translationX: (size.width - seen.width * scale) / 2, y: (size.height - seen.height * scale) / 2)),
      at: .zero)
    let whole = AVMutableVideoCompositionInstruction()
    whole.timeRange = CMTimeRange(start: .zero, duration: duration)
    whole.layerInstructions = [layer]
    let composition = AVMutableVideoComposition()
    composition.renderSize = size
    composition.frameDuration = CMTime(value: 1, timescale: 30)
    composition.instructions = [whole]
    // Bright phone video (HDR) becomes ordinary colours here.
    composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    return composition
  }

  /// Moves one track. Unchecked: each output and input is used by one task only.
  private struct Pump: @unchecked Sendable {
    let output: AVAssetReaderOutput
    let input: AVAssetWriterInput
    let writer: AVAssetWriter

    func run() async throws {
      while let sample = output.copyNextSampleBuffer() { try await append(sample) }
      input.markAsFinished()
    }

    /// 30 frames every second, even where the source has fewer: a still moment is one long frame, and Meta refuses that.
    func runEvenly(until end: CMTime, _ progress: (Double) -> Void) async throws {
      var next = 0
      func fill(with sample: CMSampleBuffer, until time: CMTime) async throws {
        while CMTime(value: CMTimeValue(next), timescale: 30) < time {
          let timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: CMTimeValue(next), timescale: 30), decodeTimeStamp: .invalid)
          try await append(CMSampleBuffer(copying: sample, withNewTiming: [timing]))
          next += 1
          progress(min(Double(next) / 30 / end.seconds, 1))
        }
      }
      var shown: CMSampleBuffer?
      while let sample = output.copyNextSampleBuffer() {
        if let shown { try await fill(with: shown, until: sample.presentationTimeStamp) }
        shown = sample
      }
      if let shown { try await fill(with: shown, until: end) }
      input.markAsFinished()
    }

    private func append(_ sample: CMSampleBuffer) async throws {
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing else { throw writer.error ?? MediaError.failed }
        try await Task.sleep(for: .milliseconds(2))
      }
      try Task.checkCancellation()
      guard input.append(sample) else { throw writer.error ?? MediaError.failed }
    }
  }
}
