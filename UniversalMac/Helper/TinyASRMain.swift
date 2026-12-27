import AVFoundation

// fnota-tinyasr links the GPL-3.0-or-later tinyasr library, so this program as a whole
// is distributed under those terms. The app only exchanges JSON lines with it.

private struct Word:Decodable { let text:String;let join:Bool? }

/// Model files stay compressed on disk, exactly as published and verified.
private func unpack(_ url:URL) throws -> [UInt8] {
 guard let file = gzopen(url.path,"rb") else { throw AppFailure.message("Dictation model not installed or its disk is disconnected") }
 defer { gzclose(file) }
 var result:[UInt8] = [],part = [UInt8](repeating:0,count:1<<20)
 while true {
  let count = gzread(file,&part,UInt32(part.count))
  guard count >= 0 else { throw AppFailure.message("Could not load the speech model; check compatibility and model files") }
  if count == 0 { break }
  result.append(contentsOf:part.prefix(Int(count)))
 }
 var status:Int32 = 0
 _ = gzerror(file,&status)
 guard status == Z_OK,!result.isEmpty else { throw AppFailure.message("Could not load the speech model; check compatibility and model files") }
 return result
}

/// Reads any recording as 16 kHz mono, a few seconds at a time.
private final class Recording {
 private let file:AVAudioFile
 private let mono:AVAudioFormat
 private let converter:AVAudioConverter
 private let output:AVAudioFormat
 private var ended = false
 init(_ url:URL) throws {
  file = try AVAudioFile(forReading:url)
  let rate = file.processingFormat.sampleRate
  guard Double(file.length) >= rate*0.1 else { throw AppFailure.message("Recording too short") }
  guard let mono = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1),
        let output = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1),
        let converter = AVAudioConverter(from:mono,to:output) else { throw AppFailure.message("PCM float audio required") }
  self.mono = mono
  self.output = output
  self.converter = converter
 }
 private func read() throws -> AVAudioPCMBuffer? {
  guard file.framePosition < file.length else { return nil }
  let capacity = AVAudioFrameCount(mono.sampleRate)
  guard let source = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:capacity),
        let result = AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:capacity) else { throw AppFailure.message("Not enough memory for audio") }
  try file.read(into:source,frameCount:capacity)
  guard source.frameLength > 0 else { return nil }
  guard let input = source.floatChannelData,let data = result.floatChannelData else { throw AppFailure.message("PCM float audio required") }
  let channels = Int(source.format.channelCount)
  result.frameLength = source.frameLength
  for index in 0..<Int(source.frameLength) {
   var sum:Float = 0
   for channel in 0..<channels { sum += input[channel][index] }
   data[0][index] = sum/Float(channels)
  }
  return result
 }
 func next() throws -> [Float]? {
  guard !ended else { return nil }
  guard let buffer = AVAudioPCMBuffer(pcmFormat:output,frameCapacity:16000*5) else { throw AppFailure.message("Not enough memory for audio") }
  var failure:(any Error)?,problem:NSError?
  let status = converter.convert(to:buffer,error:&problem) { _,state in
   do {
    if let next = try self.read() { state.pointee = .haveData;return next }
   } catch { failure = error }
   state.pointee = .endOfStream
   return nil
  }
  if let error = failure ?? problem { throw error }
  if status == .endOfStream { ended = true }
  guard buffer.frameLength > 0,let data = buffer.floatChannelData else { return nil }
  return Array(UnsafeBufferPointer(start:data[0],count:Int(buffer.frameLength)))
 }
}

@main enum TinyASRMain {
 private static var threads:UInt32 {
  var count:Int32 = 0,size = MemoryLayout<Int32>.size
  return sysctlbyname("hw.perflevel0.physicalcpu",&count,&size,nil,0) == 0 && count > 0 ? UInt32(count) : 1
 }

 /// The library recognizes one language at a time. Russian and Ukrainian are easy to mix up in
 /// a short phrase, so Ukrainian takes part only when it is among the user's macOS languages.
 private static func detectLanguage(_ audio:[Float],vad:[UInt8],model:[UInt8]) -> String {
  let preferred = Locale.preferredLanguages.map { String($0.prefix(2)) }
  let candidates = ["ru","en"] + (preferred.contains("uk") ? ["uk"] : [])
  let fallback = preferred.first(where:candidates.contains) ?? "ru"
  guard let detector = tinylid_load(model,model.count) else { return fallback }
  defer { tinylid_free(detector) }
  tinylid_set_threads(detector,threads)
  guard tinylid_set_vad(detector,vad,vad.count) == 0 else { return fallback }
  var code = [CChar](repeating:0,count:32)
  guard tinylid_detect(detector,audio,audio.count,candidates.joined(separator:","),&code,code.count,nil) == 1 else { return fallback }
  return String(cString:code)
 }

 private static func transcribe(_ url:URL,folder:URL) throws -> String {
  let recording = try Recording(url)
  let vad = try unpack(folder.appendingPathComponent("silero_vad.onnx.gz"))
  var problem = [CChar](repeating:0,count:512)
  let models:OpaquePointer = try {
   let weights = try unpack(folder.appendingPathComponent("model.tzf.gz"))
   guard let models = tinyasr_load(weights,weights.count,vad,vad.count,&problem,problem.count) else {
    throw AppFailure.message("Could not load the speech model; check compatibility and model files")
   }
   return models
  }()
  defer { tinyasr_free(models) }
  tinyasr_set_threads(models,threads)
  let paragraphs = try unpack(folder.appendingPathComponent("tinypar.tpar.gz"))
  guard tinyasr_set_para(models,paragraphs,paragraphs.count,&problem,problem.count) == 1 else {
   throw AppFailure.message("Could not load the speech model; check compatibility and model files")
  }

  // The first minute is enough to tell the language.
  var start:[Float] = []
  while start.count < 16000*60,let part = try recording.next() { start += part }
  let language = detectLanguage(start,vad:vad,model:try unpack(folder.appendingPathComponent("tinylid.bin.gz")))
  guard let job = tinyasr_file_new(models,language,0,&problem,problem.count) else {
   throw AppFailure.message("Could not load the speech model; check compatibility and model files")
  }
  defer { tinyasr_file_free(job) }

  var text = ""
  func drain() throws {
   while let json = tinyasr_file_next(job) {
    for word in try JSONDecoder().decode([Word].self,from:Data(String(cString:json).utf8)) {
     if !text.isEmpty,word.join != true,text.last?.isNewline != true { text += " " }
     text += word.text
    }
    // Whitespace tells the app that a long recording is still in progress.
    try FileHandle.standardOutput.write(contentsOf:Data([32]))
   }
  }
  tinyasr_file_push(job,start,start.count)
  try drain()
  while let part = try recording.next() {
   tinyasr_file_push(job,part,part.count)
   try drain()
  }
  tinyasr_file_finish(job)
  try drain()
  return text.trimmingCharacters(in:.whitespacesAndNewlines)
 }

 static func main() {
  while let line = readLine() {
   let reply:InferenceReply
   do {
    let request = try JSONDecoder().decode(InferenceRequest.self,from:Data(line.utf8))
    reply = InferenceReply(output:try transcribe(URL(fileURLWithPath:request.input),folder:URL(fileURLWithPath:request.folder,isDirectory:true)),error:nil)
   } catch { reply = InferenceReply(output:nil,error:error.localizedDescription) }
   guard var data = try? JSONEncoder().encode(reply) else { return }
   data.append(10)
   guard (try? FileHandle.standardOutput.write(contentsOf:data)) != nil else { return }
  }
 }
}
