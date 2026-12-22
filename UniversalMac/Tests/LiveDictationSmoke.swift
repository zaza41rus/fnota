import AVFoundation
@main struct LiveDictationSmoke {
 static func main() async throws {
  let model = SpeechModel.gigaAMV4RNNT
  let folder = URL(fileURLWithPath:CommandLine.arguments[1])
  let file = try AVAudioFile(forReading:URL(fileURLWithPath:CommandLine.arguments[2]))
  let speech = LiveSpeechSession { print("partial",$0.count) }
  for try await _ in speech.prepare(model:model,folder:folder) {}
  let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:2048)!
  while file.framePosition < file.length {
   try file.read(into:buffer)
   speech.accept(buffer)
  }
  let words = await speech.finish()
  print("final",words.count,words.joined(separator:" "))
  guard words.count >= 12 else { throw CocoaError(.fileReadCorruptFile) }
 }
}
