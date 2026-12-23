import AVFoundation
import Flutter

/// Folds interleaved signed 16-bit PCM into (rms, peak) byte pairs per 100 ms,
/// over all channels: the Dart `PeakAccumulator` / `waveformByte` formula
/// (waveform_peaks.dart), as Android's `PeakBucketer`.
final class PeakBucketer {
  private let channels: Int
  private let framesPerBucket: Int
  private var out = Data()
  private var bucketFrames = 0
  private var bucketPeak = 0
  private var sumSquares = 0.0
  private(set) var frames = 0

  init(channels: Int, sampleRate: Int) {
    self.channels = channels
    framesPerBucket = max(1, sampleRate / 10)
  }

  /// Whole frames; a leftover partial frame is dropped.
  func add(_ pcm: UnsafeBufferPointer<Int16>) {
    var i = 0
    while i + channels <= pcm.count {
      for c in 0..<channels {
        let s = Int(pcm[i + c])  // Int: abs(Int16.min) traps
        sumSquares += Double(s * s)
        bucketPeak = max(bucketPeak, abs(s))
      }
      i += channels
      frames += 1
      bucketFrames += 1
      if bucketFrames == framesPerBucket { close() }
    }
  }

  private func close() {
    let rms = (sumSquares / Double(bucketFrames * channels)).squareRoot() / 32768
    out.append(Self.byte(rms))
    out.append(Self.byte(Double(bucketPeak) / 32768))
    bucketFrames = 0
    bucketPeak = 0
    sumSquares = 0
  }

  /// Closes a partial last bucket.
  func finish() -> Data {
    if bucketFrames > 0 { close() }
    return out
  }

  static func byte(_ v: Double) -> UInt8 {
    let a = abs(v)
    if a == 0 { return 0 }
    let scaled = (20 * log10(a) + 60) / 60
    return UInt8((min(1, max(0, scaled)) * 255).rounded())
  }
}

/// iOS side of `com.navis.app/waveform`: `peaks` {job, input} ->
/// {code, peaks, frames, sampleRate} and `cancel` {job}, the shape of Android's
/// `NavisRenderAndroid`. One file at a time on a utility queue, streamed. It
/// only reads the file: no player, no audio session.
final class WaveformReader {
  private final class Job {
    private let lock = NSLock()
    private var flag = false
    var cancelled: Bool { lock.withLock { flag } }
    func cancel() { lock.withLock { flag = true } }
  }

  private let queue = DispatchQueue(label: "com.navis.app.waveform", qos: .utility)
  private var jobs: [String: Job] = [:]  // main thread only

  static func attach(messenger: FlutterBinaryMessenger) {
    let reader = WaveformReader()
    FlutterMethodChannel(name: "com.navis.app/waveform", binaryMessenger: messenger)
      .setMethodCallHandler { reader.handle($0, result: $1) }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    guard let id = arguments?["job"] as? String else {
      result(FlutterError(code: "bad_args", message: "job is required", details: nil))
      return
    }
    switch call.method {
    case "cancel":
      jobs[id]?.cancel()
      result(nil)
    case "peaks":
      guard let input = arguments?["input"] as? String else {
        result(FlutterError(code: "bad_args", message: "input is required", details: nil))
        return
      }
      let job = Job()
      jobs[id] = job
      queue.async {
        let reply = Self.read(path: input) { job.cancelled }
        DispatchQueue.main.async {
          self.jobs[id] = nil
          result(reply)
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Decodes the file at [path] to s16 at its own rate and channels and buckets
  /// it. Never throws: the answer's `code` says what happened.
  static func read(path: String, cancelled: () -> Bool) -> [String: Any] {
    let url = URL(fileURLWithPath: path)
    let reply = decode(url, cancelled: cancelled)
    // AVFoundation picks the demuxer by the file's name, and a cached file can
    // be `.bin` or named for a format the server did not send: try once more
    // under the name its first bytes call for.
    let code = reply["code"] as? String
    guard code != "ok", code != "cancelled", let type = sniffedExtension(url),
      type != url.pathExtension.lowercased()
    else { return reply }
    let link = FileManager.default.temporaryDirectory
      .appendingPathComponent("waveform-link-\(UUID().uuidString).\(type)")
    guard (try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)) != nil
    else { return reply }
    defer { try? FileManager.default.removeItem(at: link) }
    return decode(link, cancelled: cancelled)
  }

  /// The extension the container's magic bytes call for, if they are known.
  private static func sniffedExtension(_ url: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 12), data.count == 12 else { return nil }
    let head = [UInt8](data)
    func has(_ tag: String, at offset: Int = 0) -> Bool {
      head[offset..<offset + tag.utf8.count].elementsEqual(tag.utf8)
    }
    if has("fLaC") { return "flac" }
    if has("ftyp", at: 4) { return "m4a" }
    if has("OggS") { return "ogg" }
    if has("RIFF") && has("WAVE", at: 8) { return "wav" }
    if has("FORM") && has("AIF", at: 8) { return "aiff" }
    if has("caff") { return "caf" }
    if has("ID3") { return "mp3" }
    if head[0] == 0xFF && head[1] & 0xF6 == 0xF0 { return "aac" }  // ADTS
    if head[0] == 0xFF && head[1] & 0xE6 == 0xE2 { return "mp3" }  // MPEG layer III
    return nil
  }

  private static func decode(_ url: URL, cancelled: () -> Bool) -> [String: Any] {
    func answer(_ code: String) -> [String: Any] { ["code": code] }
    if cancelled() { return answer("cancelled") }

    let asset = AVURLAsset(
      url: url,
      options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let loaded = DispatchSemaphore(value: 0)
    var found: AVAssetTrack?
    asset.loadTracks(withMediaType: .audio) { tracks, _ in
      found = tracks?.first
      loaded.signal()
    }
    // A stalled load must not hold the queue: a cancel still ends the job.
    while loaded.wait(timeout: .now() + 0.1) == .timedOut {
      if cancelled() {
        asset.cancelLoading()
        return answer("cancelled")
      }
    }
    guard let track = found, let reader = try? AVAssetReader(asset: asset) else {
      return answer("unsupported")
    }
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { return answer("unsupported") }
    reader.add(output)
    guard reader.startReading() else { return answer("unsupported") }
    defer { if reader.status == .reading { reader.cancelReading() } }

    var bucketer: PeakBucketer?
    var format = (rate: 0, channels: 0)
    var pcm: [Int16] = []
    var failure: String?
    var more = true
    while more && failure == nil {
      if cancelled() { return answer("cancelled") }
      // Drained per buffer, so a long file never piles up in memory.
      autoreleasepool {
        guard let buffer = output.copyNextSampleBuffer() else {
          more = false
          return
        }
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        let samples = CMBlockBufferGetDataLength(block) / 2
        if samples == 0 { return }
        // The decoder's own format: it can differ from the track's (HE-AAC).
        guard let description = CMSampleBufferGetFormatDescription(buffer),
          let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
          basic.mSampleRate > 0, basic.mChannelsPerFrame > 0
        else {
          failure = "format"
          return
        }
        let current = (rate: Int(basic.mSampleRate), channels: Int(basic.mChannelsPerFrame))
        if bucketer == nil {
          format = current
          bucketer = PeakBucketer(channels: current.channels, sampleRate: current.rate)
        } else if current != format {
          failure = "format"
          return
        }
        if pcm.count < samples { pcm = [Int16](repeating: 0, count: samples) }
        let status = pcm.withUnsafeMutableBytes {
          CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: samples * 2, destination: $0.baseAddress!)
        }
        guard status == kCMBlockBufferNoErr else {
          failure = "codec"
          return
        }
        pcm.withUnsafeBufferPointer {
          bucketer?.add(UnsafeBufferPointer(rebasing: $0[0..<samples]))
        }
      }
    }
    if let failure { return answer(failure) }
    // A nil buffer is also how a failed read ends.
    guard reader.status == .completed else { return answer("codec") }
    guard let bucketer, bucketer.frames > 0 else { return answer("empty") }
    return [
      "code": "ok",
      "peaks": FlutterStandardTypedData(bytes: bucketer.finish()),
      "frames": bucketer.frames,
      "sampleRate": format.rate,
    ]
  }
}
