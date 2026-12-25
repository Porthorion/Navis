import AVFoundation
import Flutter
import XCTest

@testable import Runner

/// The iOS waveform reader: the same bucket values as the Dart
/// `bucketPcm16` tests (waveform_peaks_test.dart).
class WaveformReaderTests: XCTestCase {
  private func sine(_ frames: Int) -> [Int16] {
    (0..<frames).map { Int16((sin(2 * Double.pi * 440 * Double($0) / 8000) * 32767).rounded()) }
  }

  private func bucket(_ pcm: [Int16], channels: Int) -> (frames: Int, bytes: [UInt8]) {
    let bucketer = PeakBucketer(channels: channels, sampleRate: 8000)
    pcm.withUnsafeBufferPointer { bucketer.add($0) }
    let bytes = [UInt8](bucketer.finish())
    return (bucketer.frames, bytes)
  }

  func testByteScale() {
    XCTAssertEqual(PeakBucketer.byte(0), 0)
    XCTAssertEqual(PeakBucketer.byte(1), 255)
    XCTAssertEqual(PeakBucketer.byte(0.5.squareRoot()), 242)
    XCTAssertEqual(PeakBucketer.byte(0.0000001), 0)
    XCTAssertEqual(PeakBucketer.byte(2), 255)
  }

  func testMonoSineWithPartialLastBucket() {
    let result = bucket(sine(2000), channels: 1)
    XCTAssertEqual(result.frames, 2000)
    XCTAssertEqual(result.bytes.count, 6)
    XCTAssertEqual(Int(result.bytes[0]), 242, accuracy: 1)
    XCTAssertEqual(result.bytes[1], 255)
    XCTAssertEqual(Int(result.bytes[4]), 242, accuracy: 12)
  }

  func testStereoReadsBothChannelsAndSurvivesFullNegativeScale() {
    let stereo: [Int16] = sine(800).flatMap { (s: Int16) -> [Int16] in [s, 0] }
    let result = bucket(stereo, channels: 2)
    XCTAssertEqual(result.bytes.count, 2)
    XCTAssertEqual(Int(result.bytes[0]), Int(PeakBucketer.byte(0.5)), accuracy: 2)
    XCTAssertEqual(result.bytes[1], 255)
    XCTAssertEqual(bucket([Int16.min], channels: 1).bytes, [255, 255])
  }

  private func file(_ name: String, _ data: Data) throws -> String {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    try data.write(to: url)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url.path
  }

  /// A 16-bit mono 8 kHz PCM WAV.
  private func wav(_ pcm: [Int16]) -> Data {
    var data = Data()
    func put32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { data.append(contentsOf: $0) } }
    func put16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { data.append(contentsOf: $0) } }
    data.append(contentsOf: Array("RIFF".utf8))
    put32(36 + pcm.count * 2)
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    put32(16)
    put16(1)
    put16(1)
    put32(8000)
    put32(16000)
    put16(2)
    put16(16)
    data.append(contentsOf: Array("data".utf8))
    put32(pcm.count * 2)
    pcm.withUnsafeBytes { data.append(contentsOf: $0) }
    return data
  }

  func testReadsAFile() throws {
    let pcm = sine(20000)
    let reply = WaveformReader.read(path: try file("waveform.wav", wav(pcm))) { false }
    XCTAssertEqual(reply["code"] as? String, "ok")
    XCTAssertEqual(reply["frames"] as? Int, 20000)
    XCTAssertEqual(reply["sampleRate"] as? Int, 8000)
    let peaks = reply["peaks"] as? FlutterStandardTypedData
    XCTAssertEqual([UInt8](peaks?.data ?? Data()), bucket(pcm, channels: 1).bytes)
  }

  func testUnreadableAndMissingFilesAreUnsupported() throws {
    let garbage = try file("waveform.opus", Data(repeating: 0x5A, count: 4096))
    XCTAssertEqual(WaveformReader.read(path: garbage) { false }["code"] as? String, "unsupported")
    XCTAssertEqual(
      WaveformReader.read(path: "/nowhere/a.mp3") { false }["code"] as? String, "unsupported")
  }

  /// One second of audio as AVFoundation writes it.
  private func encoded(_ format: AudioFormatID, _ name: String) throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defer { try? FileManager.default.removeItem(at: url) }
    try autoreleasepool {
      let file = try AVAudioFile(
        forWriting: url,
        settings: [
          AVFormatIDKey: format, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
          AVLinearPCMBitDepthKey: 16,
        ])
      let buffer = try XCTUnwrap(
        AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100))
      buffer.frameLength = 44100
      try file.write(from: buffer)
    }
    return try Data(contentsOf: url)
  }

  /// Silent MPEG-1 Layer III frames (128 kbit/s, 44.1 kHz).
  private var mp3: Data {
    let frame = [0xFF, 0xFB, 0x90, 0x64] + [UInt8](repeating: 0, count: 413)
    return Data(Array([[UInt8]](repeating: frame, count: 40).joined()))
  }

  /// The rolling cache can name a file `.bin`, or after a format the server
  /// did not send.
  func testReadsByContentWhenTheNameIsWrong() throws {
    let sources = [
      ("mp3", mp3),
      ("m4a", try encoded(kAudioFormatMPEG4AAC, "source.m4a")),
      ("flac", try encoded(kAudioFormatFLAC, "source.flac")),
      ("wav", wav(sine(8000))),
    ]
    for (type, data) in sources {
      let named = WaveformReader.read(path: try file("right.\(type)", data)) { false }
      let frames = try XCTUnwrap(named["frames"] as? Int, type)
      for name in ["mp3", "m4a", "flac", "wav", "bin"] where name != type {
        let path = try file("\(type)-as.\(name)", data)
        let reply = WaveformReader.read(path: path) { false }
        XCTAssertEqual(reply["code"] as? String, "ok", "\(type) named .\(name)")
        // One MP3 frame of slack: iOS reads a misnamed mp3 without the
        // 529-sample decoder delay it adds under the right name.
        XCTAssertEqual(
          reply["frames"] as? Int ?? 0, frames, accuracy: 1152, "\(type) named .\(name)")
      }
    }
    let left = try FileManager.default.contentsOfDirectory(
      atPath: FileManager.default.temporaryDirectory.path)
    XCTAssertEqual(left.filter { $0.hasPrefix("waveform-link-") }, [])
    let fake = try file("fake.bin", Data("fLaC".utf8) + Data(repeating: 0x5A, count: 4096))
    XCTAssertEqual(WaveformReader.read(path: fake) { false }["code"] as? String, "unsupported")
  }

  func testCancelBeforeAndDuringTheRead() throws {
    let path = try file("waveform-long.wav", wav(sine(400_000)))
    XCTAssertEqual(WaveformReader.read(path: path) { true }["code"] as? String, "cancelled")
    var asked = 0
    let reply = WaveformReader.read(path: path) {
      asked += 1
      return asked > 3
    }
    XCTAssertEqual(reply["code"] as? String, "cancelled")
  }
}
