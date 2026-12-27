import AVFoundation

/// Keeps one audio format for a whole recording when the microphone changes midway.
final class FormatAdapter: @unchecked Sendable {
 private final class Pending: @unchecked Sendable {
  var buffer:AVAudioPCMBuffer?
  init(_ buffer:AVAudioPCMBuffer) { self.buffer = buffer }
 }
 private let output:AVAudioFormat
 private let converter:AVAudioConverter
 init?(from input:AVAudioFormat,to output:AVAudioFormat) {
  guard let converter = AVAudioConverter(from:input,to:output) else { return nil }
  if input.channelCount != output.channelCount {
   converter.channelMap = Array(repeating:NSNumber(value:0),count:Int(output.channelCount))
  }
  self.output = output
  self.converter = converter
 }
 func convert(_ buffer:AVAudioPCMBuffer)->AVAudioPCMBuffer? {
  let frames = Double(buffer.frameLength)*output.sampleRate/buffer.format.sampleRate
  guard let result = AVAudioPCMBuffer(pcmFormat:output,frameCapacity:AVAudioFrameCount(frames)+1024) else { return nil }
  let pending = Pending(buffer)
  var error:NSError?
  let status = converter.convert(to:result,error:&error) { _,state in
   guard let next = pending.buffer else { state.pointee = .noDataNow;return nil }
   pending.buffer = nil
   state.pointee = .haveData
   return next
  }
  return status == .error || result.frameLength == 0 ? nil : result
 }
}
