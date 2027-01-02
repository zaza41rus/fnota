import AVFoundation

// fnota-tinyasr links the tinyasr library (Apache-2.0). The app only exchanges JSON lines with it.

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

private var threads:UInt32 {
 var count:Int32 = 0,size = MemoryLayout<Int32>.size
 return sysctlbyname("hw.perflevel0.physicalcpu",&count,&size,nil,0) == 0 && count > 0 ? UInt32(count) : 1
}

/// A language with a model of its own has it in a file named after it; the rest share one.
private func modelName(_ language:String,in folder:URL)->String {
 let own = language+".tzf.gz"
 return FileManager.default.fileExists(atPath:folder.appendingPathComponent(own).path) ? own : "model.tzf.gz"
}

private func loadModels(_ folder:URL,_ name:String,vad:[UInt8]) throws -> OpaquePointer {
 var problem = [CChar](repeating:0,count:512)
 let weights = try unpack(folder.appendingPathComponent(name))
 guard let models = tinyasr_load(weights,weights.count,vad,vad.count,&problem,problem.count) else {
  throw AppFailure.message("Could not load the speech model; check compatibility and model files")
 }
 tinyasr_set_threads(models,threads)
 return models
}

/// The library recognizes one language at a time. Russian and Ukrainian are easy to mix up in
/// a short phrase, so Ukrainian takes part only when it is among the user's macOS languages.
private final class LanguageDetector {
 private static let preferred = Locale.preferredLanguages.map { String($0.prefix(2)) }
 private static let candidates = ["ru","en"] + (preferred.contains("uk") ? ["uk"] : [])
 static let fallback = preferred.first(where:candidates.contains) ?? "ru"
 private let model:OpaquePointer
 init(_ folder:URL,vad:[UInt8]) throws {
  let data = try unpack(folder.appendingPathComponent("tinylid.bin.gz"))
  guard let model = tinylid_load(data,data.count) else {
   throw AppFailure.message("Could not load the speech model; check compatibility and model files")
  }
  self.model = model
  tinylid_set_threads(model,threads)
  tinylid_set_vad(model,vad,vad.count)
 }
 deinit { tinylid_free(model) }
 func detect(_ audio:[Float])->(code:String,confidence:Float)? {
  var code = [CChar](repeating:0,count:32),confidence:Float = 0
  guard tinylid_detect(model,audio,audio.count,Self.candidates.joined(separator:","),&code,code.count,&confidence) == 1 else { return nil }
  return (String(cString:code),confidence)
 }
 func speech(_ audio:[Float])->Int {
  var output = [Float](repeating:0,count:audio.count)
  return Int(tinylid_speech(model,audio,audio.count,&output))
 }
}

private struct LiveWord:Decodable {
 let text:String;let start:Double;let end:Double
 var middle:Double { (start+end)/2 }
 var letters:String { text.lowercased().replacingOccurrences(of:"ё",with:"е").filter { $0.isLetter || $0.isNumber } }
}
private struct LiveEvent:Decodable { let type:String;let words:[LiveWord]?;let open:[LiveWord]? }

/// Speaks the protocol of fnota-speech-worker. Every reply holds only words that will not change,
/// because the app cannot edit text it has already inserted.
private final class LiveDictation {
 private let folder:URL
 private let vad:[UInt8]
 private var loaded:[String:OpaquePointer] = [:]
 private let detector:LanguageDetector
 private let byWords:Bool
 private var session:OpaquePointer?
 private var converter:AVAudioConverter?
 private var waiting:[Float] = []
 private var checked = 0
 private var emittedUntil = -1.0
 private var emitted:[LiveWord] = []
 private var previous:[LiveWord]?

 init(_ folder:URL,byWords:Bool) throws {
  self.folder = folder
  vad = try unpack(folder.appendingPathComponent("silero_vad.onnx.gz"))
  detector = try LanguageDetector(folder,vad:vad)
  self.byWords = byWords
  // The likely language is ready before speech; another one loads once it is heard.
  _ = try load(LanguageDetector.fallback)
 }
 private func load(_ language:String) throws -> OpaquePointer {
  let name = modelName(language,in:folder)
  if let models = loaded[name] { return models }
  let models = try loadModels(folder,name,vad:vad)
  loaded[name] = models
  return models
 }
 deinit {
  reset()
  loaded.values.forEach(tinyasr_free)
 }
 func reset() {
  if let session { tinyasr_session_free(session) }
  session = nil
  converter = nil
  waiting = []
  checked = 0
  emittedUntil = -1
  emitted = []
  previous = nil
 }

 private func resample(_ samples:[Float],rate:Double,finished:Bool)->[Float]? {
  if rate == 16000 { return samples }
  guard let input = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1),
        let output = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1) else { return nil }
  if converter == nil { converter = AVAudioConverter(from:input,to:output) }
  guard let converter,converter.inputFormat == input else { return nil }
  var pending:AVAudioPCMBuffer?
  if !samples.isEmpty {
   guard let buffer = AVAudioPCMBuffer(pcmFormat:input,frameCapacity:AVAudioFrameCount(samples.count)) else { return nil }
   buffer.frameLength = AVAudioFrameCount(samples.count)
   samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from:$0.baseAddress!,count:samples.count) }
   pending = buffer
  }
  var result:[Float] = []
  while true {
   guard let buffer = AVAudioPCMBuffer(pcmFormat:output,frameCapacity:16000) else { return nil }
   var problem:NSError?
   let status = converter.convert(to:buffer,error:&problem) { _,state in
    if let next = pending { pending = nil;state.pointee = .haveData;return next }
    state.pointee = finished ? .endOfStream : .noDataNow
    return nil
   }
   guard status != .error else { return nil }
   result.append(contentsOf:UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength)))
   if status != .haveData || buffer.frameLength == 0 { return result }
  }
 }

 /// Waits for one second of speech, or up to 2.5 when the language is unclear.
 private func chooseLanguage(finished:Bool)->String? {
  if finished { return detector.detect(waiting)?.code ?? LanguageDetector.fallback }
  guard waiting.count >= 16000,waiting.count-checked >= 4800 else { return nil }
  checked = waiting.count
  let speech = detector.speech(waiting)
  if speech <= 0,waiting.count > 16000*10 {
   // Nobody has spoken yet: keep only the last seconds.
   waiting.removeFirst(waiting.count-16000*3)
   checked = waiting.count
  }
  guard speech >= 16000,let found = detector.detect(waiting) else { return nil }
  return found.confidence >= 0.5 || speech >= 40000 ? found.code : nil
 }

 private func events(_ json:UnsafePointer<CChar>?)->[LiveEvent] {
  guard let json else { return [] }
  return (try? JSONDecoder().decode([LiveEvent].self,from:Data(String(cString:json).utf8))) ?? []
 }
 private func newWords(_ event:LiveEvent)->[String] {
  var result:[LiveWord] = []
  if event.type == "commit",let words = event.words,let last = words.last {
   result = words.filter { $0.middle > emittedUntil }
   emittedUntil = max(emittedUntil,last.end)
   previous = nil
  } else if byWords,event.type == "partial",let open = event.open,!open.isEmpty {
   // A word is settled once three more follow it and two passes in a row agree on it.
   if let previous {
    for word in open.dropLast(3) where word.middle > emittedUntil {
     guard previous.contains(where:{ $0.text == word.text && abs($0.end-word.end) < 0.5 }) else { break }
     result.append(word)
     emittedUntil = word.end
    }
   }
   previous = open
  }
  // A new pass can move a word slightly later, so it looks new although it is already out.
  if let last = emitted.last {
   for count in stride(from:min(result.count,emitted.count),to:0,by:-1)
   where result.prefix(count).map(\.letters) == emitted.suffix(count).map(\.letters) {
    if result[count-1].end-last.end < 0.4 { result.removeFirst(count) }
    break
   }
  }
  emitted = Array((emitted+result).suffix(4))
  return result.map(\.text)
 }

 func feed(_ samples:[Float],rate:Double,finished:Bool)->String? {
  guard var audio = resample(samples,rate:rate,finished:finished) else { return nil }
  if session == nil {
   waiting += audio
   guard let language = chooseLanguage(finished:finished) else { return "" }
   guard let models = try? load(language) else { return nil }
   session = tinyasr_session_new(models,language,nil,0,0,nil,0)
   audio = waiting
   waiting = []
  }
  guard let session else { return nil }
  var words = events(tinyasr_session_push(session,audio,audio.count)).flatMap(newWords)
  if finished {
   words += events(tinyasr_session_finish(session)).flatMap(newWords)
   // The library marks an unfinished last sentence with dots nobody dictated.
   if let last = words.last,last.hasSuffix("...") { words[words.count-1] = String(last.dropLast(3)) }
  }
  return words.filter { !$0.isEmpty }.joined(separator:" ")
 }

 private static func reply(_ text:String)->Bool {
  let bytes = Array(text.utf8)
  let header:[Int32] = [bytes.isEmpty ? 0 : 1,Int32(bytes.count)]
  return fwrite(header,8,1,stdout) == 1 && (bytes.isEmpty || fwrite(bytes,1,bytes.count,stdout) == bytes.count) && fflush(stdout) == 0
 }
 static func run(folder:URL,byWords:Bool) {
  setvbuf(stdin,nil,_IONBF,0)
  guard let live = try? LiveDictation(folder,byWords:byWords),reply("") else { return }
  var idle = false
  while true {
   if idle {
    var descriptor = pollfd(fd:STDIN_FILENO,events:Int16(POLLIN),revents:0)
    var status:Int32
    repeat { status = poll(&descriptor,1,20000) } while status < 0 && errno == EINTR
    guard status > 0,descriptor.revents & Int16(POLLIN) != 0 else { return }
   }
   var packet:[Int32] = [0,0,0]
   guard fread(&packet,12,1,stdin) == 1 else { return }
   if idle {
    guard packet[0] == -1 else { return }
    live.reset()
    guard reply("") else { return }
    idle = false
    continue
   }
   let count = Int(packet[0])
   guard count >= 0,count <= 1048576,packet[1] > 0,packet[1] <= 768000 else { return }
   var samples = [Float](repeating:0,count:count)
   guard count == 0 || fread(&samples,4,count,stdin) == count,
         let text = autoreleasepool(invoking:{ live.feed(samples,rate:Double(packet[1]),finished:packet[2] != 0) }),reply(text) else { return }
   idle = packet[2] != 0
  }
 }
}

@main enum TinyASRMain {
 private static func transcribe(_ url:URL,folder:URL) throws -> String {
  let recording = try Recording(url)
  let vad = try unpack(folder.appendingPathComponent("silero_vad.onnx.gz"))
  // The first minute is enough to tell the language.
  var start:[Float] = []
  while start.count < 16000*60,let part = try recording.next() { start += part }
  let language = try LanguageDetector(folder,vad:vad).detect(start)?.code ?? LanguageDetector.fallback
  let models = try loadModels(folder,modelName(language,in:folder),vad:vad)
  defer { tinyasr_free(models) }
  var problem = [CChar](repeating:0,count:512)
  let paragraphs = try unpack(folder.appendingPathComponent("tinypar.tpar.gz"))
  guard tinyasr_set_para(models,paragraphs,paragraphs.count,&problem,problem.count) == 1 else {
   throw AppFailure.message("Could not load the speech model; check compatibility and model files")
  }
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
  text = text.trimmingCharacters(in:.whitespacesAndNewlines)
  // The library marks an unfinished last sentence with dots nobody dictated.
  return text.hasSuffix("...") ? String(text.dropLast(3)) : text
 }

 static func main() {
  if CommandLine.arguments.count == 4,CommandLine.arguments[1] == "live" {
   LiveDictation.run(folder:URL(fileURLWithPath:CommandLine.arguments[3],isDirectory:true),byWords:CommandLine.arguments[2] == TinyASRInsertion.words.rawValue)
   return
  }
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
