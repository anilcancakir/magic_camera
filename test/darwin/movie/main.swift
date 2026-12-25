// Tests MovieWriter.swift with generated frames and sound. ci.yml has the command.

import AVFoundation
import CoreImage
import Foundation

let directory = FileManager.default.temporaryDirectory
  .appendingPathComponent("magic_camera-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

let wide = frame(redAndBlue(width: 640, height: 360), width: 640, height: 360)
let tall = frame(redAndBlue(width: 360, height: 640), width: 360, height: 640)

func file(_ name: String) -> URL { directory.appendingPathComponent("\(name).mp4") }

/// The time of a frame, on a clock that began long ago.
func time(_ index: Int) -> CMTime { CMTime(value: CMTimeValue(3000 + index), timescale: 30) }

/// As a camera, but it waits for the encoder instead of losing the frame.
func append(_ frame: CVPixelBuffer, _ index: Int, angle: Int = 0, to writer: MovieWriter) throws {
  while try !writer.append(frame, at: time(index), angle: angle), !writer.isFull, !writer.isBroken {
    usleep(2000)
  }
}

func finished(_ writer: MovieWriter) -> MovieWriter.Movie? {
  let end = DispatchSemaphore(value: 0)
  var movie: MovieWriter.Movie?
  writer.finish {
    movie = $0
    end.signal()
  }
  end.wait()
  return movie
}

func length(_ url: URL) -> Double { AVURLAsset(url: url).duration.seconds }

/// A tenth of a second of silence.
func silence(at time: CMTime) -> CMSampleBuffer {
  let format = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 1, interleaved: true)!
  var timing = CMSampleTimingInfo(
    duration: CMTime(value: 1, timescale: 44100), presentationTimeStamp: time,
    decodeTimeStamp: .invalid)
  var block: CMBlockBuffer?
  CMBlockBufferCreateWithMemoryBlock(
    allocator: nil, memoryBlock: nil, blockLength: 8820, blockAllocator: nil,
    customBlockSource: nil, offsetToData: 0, dataLength: 8820,
    flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
  CMBlockBufferFillDataBytes(
    with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: 8820)
  var sample: CMSampleBuffer?
  CMSampleBufferCreate(
    allocator: nil, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
    formatDescription: format.formatDescription, sampleCount: 4410, sampleTimingEntryCount: 1,
    sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
    sampleBufferOut: &sample)
  return sample!
}

// MARK: - A whole movie

let whole = try MovieWriter(url: file("whole"))
for index in 0..<60 { try append(wide, index, to: whole) }
let movie = finished(whole)
check(
  movie?.duration == 2000 && movie?.width == 640 && movie?.height == 360,
  "60 frames are two seconds", "\(String(describing: movie))")
check(abs(length(file("whole")) - 2) < 0.05, "and the file says so", "\(length(file("whole")))")
let tracks = AVURLAsset(url: file("whole")).tracks
check(tracks.map(\.mediaType) == [.video], "no sound is written that nobody asked for")
let format = tracks[0].formatDescriptions[0] as! CMFormatDescription
check(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264, "the frames are H.264")

// MARK: - With sound

let loud = try MovieWriter(url: file("loud"), soundSettings: MovieWriter.plainSound)
for index in 0..<30 {
  if index % 3 == 0 { loud.append(sound: silence(at: time(index))) }
  try append(wide, index, to: loud)
}
check(finished(loud)?.duration == 1000, "a movie with sound has its length")
check(
  AVURLAsset(url: file("loud")).tracks(withMediaType: .audio).count == 1, "and its sound")

// MARK: - The longest duration

let limited = try MovieWriter(url: file("limited"), limit: 500)
for index in 0..<30 { try append(wide, index, to: limited) }
check(limited.isFull, "a movie says that it is long enough")
check(finished(limited)?.duration == 500, "and is no longer than that")
check(abs(length(file("limited")) - 0.5) < 0.05, "nor is its file", "\(length(file("limited")))")

// MARK: - A phone that is turned

let turned = try MovieWriter(url: file("turned"))
for index in 0..<15 { try append(tall, index, angle: 90, to: turned) }
for index in 15..<30 { try append(wide, index, angle: 0, to: turned) }
let turnedMovie = finished(turned)
check(
  turnedMovie?.width == 360 && turnedMovie?.height == 640 && turnedMovie?.duration == 1000,
  "a movie keeps the shape that it began with", "\(String(describing: turnedMovie))")
let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file("turned")))
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero
let late = try generator.copyCGImage(at: CMTime(value: 25, timescale: 30), actualTime: nil)
check(
  isRed(late, 0.5, 0.25) && !isRed(late, 0.5, 0.75),
  "and a later frame is turned back to it, clockwise")

// MARK: - Cut short

let short = try MovieWriter(url: file("short"))
for index in 0..<20 { try append(wide, index, to: short) }
check(finished(short)?.duration == 667, "an interrupted movie ends with its last frame")
check(abs(length(file("short")) - 0.667) < 0.05, "and can be opened", "\(length(file("short")))")

let empty = try MovieWriter(url: file("empty"))
check(
  finished(empty) == nil && !FileManager.default.fileExists(atPath: file("empty").path),
  "one without a frame leaves no file")

let cancelled = try MovieWriter(url: file("cancelled"))
for index in 0..<10 { try append(wide, index, to: cancelled) }
cancelled.cancel()
check(
  !FileManager.default.fileExists(atPath: file("cancelled").path), "nor does one nobody wants")

// The system took the encoder away: the file never got its end. A copy stands in for it.
let torn = try MovieWriter(url: file("torn"))
for index in 0..<120 { try append(wide, index, to: torn) }
Thread.sleep(forTimeInterval: 1)
try FileManager.default.copyItem(at: file("torn"), to: file("copy"))
let left = AVURLAsset(url: file("copy"))
check(
  left.isPlayable && left.duration.seconds >= 1, "a torn file plays until its last second",
  "\(left.duration.seconds)")
torn.cancel()

try FileManager.default.removeItem(at: directory)
endOfChecks()
