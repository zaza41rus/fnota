import AVFoundation
@main struct FormatAdapterSmoke {
 static func main() {
  for (rate,channels,target,outputs) in [(24000.0,1,48000.0,1),(48000,2,44100,1),(16000,1,48000,2),(44100,3,48000,1)] {
   let input = channels > 2
    ? AVAudioFormat(standardFormatWithSampleRate:rate,channelLayout:AVAudioChannelLayout(layoutTag:kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels))!)
    : AVAudioFormat(standardFormatWithSampleRate:rate,channels:AVAudioChannelCount(channels))!
   let output = AVAudioFormat(standardFormatWithSampleRate:target,channels:AVAudioChannelCount(outputs))!
   guard let adapter = FormatAdapter(from:input,to:output) else { fatalError("no converter \(input) → \(output)") }
   var frames = 0,peak:Float = 0,phase = 0.0
   for _ in 0..<400 {
    let buffer = AVAudioPCMBuffer(pcmFormat:input,frameCapacity:2048)!
    buffer.frameLength = 2048
    for index in 0..<2048 {
     phase += 2 * .pi * 440/rate
     for channel in 0..<channels { buffer.floatChannelData![channel][index] = Float(sin(phase))*0.5 }
    }
    guard let converted = adapter.convert(buffer) else { continue }
    precondition(converted.format == output)
    frames += Int(converted.frameLength)
    for index in 0..<Int(converted.frameLength) { peak = max(peak,abs(converted.floatChannelData![outputs-1][index])) }
   }
   // The resampler holds back a fixed tail. A loss per buffer would add up to far more here.
   let expected = 400*2048*target/rate
   precondition(abs(Double(frames)-expected) < 2100,"\(frames) of \(expected)")
   precondition(peak > 0.4 && peak < 0.6,"peak \(peak)")
  }
  print("PASS microphone format changes keep duration and level")
 }
}
