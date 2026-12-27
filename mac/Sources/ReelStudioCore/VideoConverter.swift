import AVFoundation
import VideoToolbox
import os

/// Makes any video into what Instagram and Facebook take: 1080×1920 (720×1280 when long) at 30 frames, H.264 in ordinary colours, AAC sound,
/// and small enough. The whole picture is kept, with black around it when its shape differs.
public enum VideoConverter {
  /// Encodes on the processor. macOS itself crashed twice while the Mac's video chip encoded a hard video.
  static let withoutTheChip: [String: Bool] = [
    kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false
  ]
  private static let soundRate = 128_000
  /// Meta's limit is 300 MB.
  static let largest = 250_000_000.0

  /// The encoder goes up to 25% over what it is asked for, whatever limit it is given, so it is asked for less.
  static let fewestBits = 200_000
  static func videoBitRate(seconds: Double, largest: Double = largest) -> Int {
    max(fewestBits, min(10_000_000, Int(largest * 8 / 1.3 / seconds) - soundRate))
  }

  /// Above about 5 minutes the bits run short: grainy video cannot go under 6 Mbit/s at full size, and looks worse there.
  static func size(bitRate: Int) -> CGSize {
    bitRate < 5_000_000 ? CGSize(width: 720, height: 1280) : CGSize(width: 1080, height: 1920)
  }

  /// `output` appears only when it is complete. The original is never touched.
  public static func convert(
    _ file: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }
  ) async throws { try await convert(file, to: output, largest: largest, progress: progress) }

  static func convert(
    _ file: URL, to output: URL, largest: Double, progress: @escaping @Sendable (Double) -> Void = { _ in }
  ) async throws {
    do { _ = try await MediaStore.info(of: file) } catch {
      if Task.isCancelled { throw CancellationError() }
      throw error
    }
    // A folder of its own: the system's writer leaves a file of its own beside the video.
    let folder = output.deletingLastPathComponent().appending(path: ".part-\(UUID())")
    let part = folder.appending(path: "video.mp4")
    defer { try? FileManager.default.removeItem(at: folder) }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      func size() throws -> Double {
        Double(try FileManager.default.attributesOfItem(atPath: part.path)[.size] as? Int ?? .max)
      }
      try await write(AVURLAsset(url: file), to: part, largest: largest, progress: progress)
      let first = try size()
      if first > largest {
        // A very busy picture took more than was asked for. Asked for less by as much, and a little more.
        try FileManager.default.removeItem(at: part)
        try await write(AVURLAsset(url: file), to: part, largest: largest * largest / first * 0.85, progress: progress)
        guard try size() <= largest else { throw MediaError.failed }
      }
      try Task.checkCancellation()
      _ = try FileManager.default.replaceItemAt(output, withItemAt: part)
    } catch {
      if Task.isCancelled { throw CancellationError() }
      throw isFullDisk(error) ? MediaError.noSpace : MediaError.failed
    }
  }

  private static func isFullDisk(_ error: any Error) -> Bool {
    if (error as? AVError)?.code == .diskFull || (error as? CocoaError)?.code == .fileWriteOutOfSpace { return true }
    let error = error as NSError
    if error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC) { return true }
    return error.underlyingErrors.contains(where: isFullDisk)
  }

  private static func write(
    _ asset: AVAsset, to file: URL, largest: Double, progress: @escaping @Sendable (Double) -> Void
  ) async throws {
    guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.notAVideo }
    // All that would be heard, together: a screen recording keeps the voice apart. Phones add the same sound again in
    // another format, and turn that one off.
    var sounds: [AVAssetTrack] = []
    for track in try await asset.loadTracks(withMediaType: .audio) {
      let (isOn, canRead) = try await track.load(.isEnabled, .isDecodable)
      if isOn && canRead { sounds.append(track) }
    }
    let duration = try await asset.load(.duration)
    let reader = try AVAssetReader(asset: asset)
    let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true

    let frames = AVAssetReaderVideoCompositionOutput(
      videoTracks: [video],
      videoSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      ])
    let rate = videoBitRate(seconds: duration.seconds, largest: largest)
    let size = size(bitRate: rate)
    frames.videoComposition = try await fitting(video, in: size, duration: duration)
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
          AVVideoAverageBitRateKey: rate,
          AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
          AVVideoMaxKeyFrameIntervalKey: 60,
          AVVideoAllowFrameReorderingKey: false,  // every group of frames stands alone, as Meta asks
        ] as [String: Any],
      ])
    var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(frames, picture)]
    if !sounds.isEmpty {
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
          AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: pcm),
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
    let job = Job(reader: reader, writer: writer, pairs: pairs, duration: duration, progress: progress)
    do {
      try await withTaskCancellationHandler {
        try await away { try job.run() }
      } onCancel: {
        job.stop(CancellationError())
      }
    } catch {
      // Both refuse to be stopped before they start, by ending the app.
      if reader.status == .reading { reader.cancelReading() }
      if writer.status == .writing { writer.cancelWriting() }
      throw error
    }
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? MediaError.failed }
  }

  /// Turned as it is seen, as large as fits, and in the middle.
  private static func fitting(_ video: AVAssetTrack, in size: CGSize, duration: CMTime) async throws
    -> AVVideoComposition
  {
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

  /// Runs slow, blocking work on a thread of its own. On Swift's few shared threads it stops the whole app.
  static func away(_ work: @escaping @Sendable () throws -> Void) async throws {
    try await withCheckedThrowingContinuation { done in
      DispatchQueue(label: "video", qos: .utility).async { done.resume(with: Result(catching: work)) }
    }
  }

  /// Moves the picture and the sound at the same time: the writer waits for one when the other is behind.
  /// Unchecked: each output and input is used on one queue only, and `failure` has a lock.
  private final class Job: @unchecked Sendable {
    private let reader: AVAssetReader
    private let writer: AVAssetWriter
    private let pairs: [(AVAssetReaderOutput, AVAssetWriterInput)]
    private let duration: CMTime
    private let progress: @Sendable (Double) -> Void
    private let failure = OSAllocatedUnfairLock<(any Error)?>(initialState: nil)

    init(
      reader: AVAssetReader, writer: AVAssetWriter, pairs: [(AVAssetReaderOutput, AVAssetWriterInput)],
      duration: CMTime, progress: @escaping @Sendable (Double) -> Void
    ) {
      (self.reader, self.writer, self.pairs) = (reader, writer, pairs)
      (self.duration, self.progress) = (duration, progress)
    }

    /// Both tracks stop at their next frame. The first reason is the one that is told.
    func stop(_ error: any Error) { failure.withLock { $0 = $0 ?? error } }
    private func check() throws { if let error = failure.withLock({ $0 }) { throw error } }

    func run() throws {
      try check()
      guard reader.startReading() else { throw reader.error ?? MediaError.failed }
      guard writer.startWriting() else { throw writer.error ?? MediaError.failed }
      writer.startSession(atSourceTime: .zero)
      // A queue for each: waiting for both on one would never end.
      let group = DispatchGroup()
      for index in pairs.indices {
        DispatchQueue(label: "video-\(index)", qos: .utility).async(group: group) { [self] in
          let (output, input) = pairs[index]
          do {
            if output.mediaType == .audio {
              while let sample = output.copyNextSampleBuffer() { try append(sample, to: input) }
            } else {
              try moveEvenly(output, to: input)
            }
            guard writer.status == .writing else { throw writer.error ?? MediaError.failed }
            input.markAsFinished()
          } catch { stop(error) }
        }
      }
      group.wait()
      try check()
      guard reader.status == .completed else { throw reader.error ?? MediaError.failed }
      guard writer.status == .writing else { throw writer.error ?? MediaError.failed }
      // On a whole frame: an end inside one is stored as an edit, and Meta asks for none.
      let frames = (duration.seconds * 30).rounded(.up)
      writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: 30))
    }

    /// 30 frames every second, even where the source has fewer: a still moment is one long frame, and Meta refuses that.
    private func moveEvenly(_ output: AVAssetReaderOutput, to input: AVAssetWriterInput) throws {
      var next: CMTimeValue = 0
      func fill(with sample: CMSampleBuffer, until time: CMTime) throws {
        while CMTime(value: next, timescale: 30) < time {
          let timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(value: next, timescale: 30),
            decodeTimeStamp: .invalid)
          try append(CMSampleBuffer(copying: sample, withNewTiming: [timing]), to: input)
          next += 1
          progress(min(Double(next) / 30 / duration.seconds, 1))
        }
      }
      var shown: CMSampleBuffer?
      while let sample = output.copyNextSampleBuffer() {
        if let shown { try fill(with: shown, until: sample.presentationTimeStamp) }
        shown = sample
      }
      guard reader.status != .failed else { throw reader.error ?? MediaError.failed }
      if let shown { try fill(with: shown, until: duration) }
    }

    private func append(_ sample: CMSampleBuffer, to input: AVAssetWriterInput) throws {
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing else { throw writer.error ?? MediaError.failed }
        try check()
        Thread.sleep(forTimeInterval: 0.002)
      }
      try check()
      guard input.append(sample) else { throw writer.error ?? MediaError.failed }
    }
  }
}
