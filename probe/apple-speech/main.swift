import AVFoundation
import Speech

func line(_ kind:String,_ fields:[Any]) { print(kind+"\t"+fields.map { "\($0)".replacingOccurrences(of:"\n",with:" ") }.joined(separator:"\t"));fflush(stdout) }
func seconds(_ d:Duration)->String { String(format:"%.3f",Double(d.components.seconds)+Double(d.components.attoseconds)/1e18) }
func open(_ path:String) throws -> AVAudioFile { try AVAudioFile(forReading:URL(fileURLWithPath:path)) }

func transcribe(_ path:String,_ locale:Locale) async throws -> String {
 let module = DictationTranscriber(locale:locale,preset:.longDictation)
 let analyzer = SpeechAnalyzer(modules:[module])
 async let text = module.results.reduce(into:"") { if $1.isFinal { $0 += String($1.text.characters) } }
 if let end = try await analyzer.analyzeSequence(from:try open(path)) { try await analyzer.finalizeAndFinish(through:end) }
 else { await analyzer.cancelAndFinishNow() }
 return try await text
}

/// Feeds audio at the speed of speech and logs when each text version arrives.
func live(_ path:String,_ locale:Locale) async throws {
 let module = DictationTranscriber(locale:locale,preset:.progressiveLongDictation)
 let analyzer = SpeechAnalyzer(modules:[module])
 let file = try open(path)
 let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module])!
 let source = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length))!
 try file.read(into:source)
 let whole = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(Double(file.length)*format.sampleRate/file.processingFormat.sampleRate)+4096)!
 let converter = AVAudioConverter(from:file.processingFormat,to:format)!
 nonisolated(unsafe) var given = false
 nonisolated(unsafe) let input = source
 var problem:NSError?
 converter.convert(to:whole,error:&problem) { _,state in
  if given { state.pointee = .endOfStream;return nil }
  given = true;state.pointee = .haveData;return input
 }
 try await analyzer.prepareToAnalyze(in:format)
 let (stream,feed) = AsyncStream<AnalyzerInput>.makeStream()
 let clock = ContinuousClock(),began = clock.now
 let name = URL(fileURLWithPath:path).lastPathComponent
 let reader = Task {
  for try await result in module.results { line("LIVE",[name,seconds(began.duration(to:clock.now)),result.isFinal ? "final" : "partial",String(result.text.characters)]) }
 }
 try await analyzer.start(inputSequence:stream)
 let step = Int(format.sampleRate/10),width = Int(format.streamDescription.pointee.mBytesPerFrame)
 var offset = 0,index = 0
 while offset < Int(whole.frameLength) {
  let count = min(step,Int(whole.frameLength)-offset)
  let part = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count))!
  part.frameLength = AVAudioFrameCount(count)
  let from = whole.audioBufferList.pointee.mBuffers.mData!,to = part.mutableAudioBufferList.pointee.mBuffers.mData!
  memcpy(to,from+offset*width,count*width)
  offset += count;index += 1
  try await Task.sleep(until:began.advanced(by:.milliseconds(100*index)),clock:clock)
  feed.yield(AnalyzerInput(buffer:part))
 }
 feed.finish()
 let ended = clock.now
 try await analyzer.finalizeAndFinishThroughEndOfInput()
 try await reader.value
 line("LIVEEND",[name,seconds(began.duration(to:ended)),seconds(ended.duration(to:clock.now))])
}

line("SF",["auth",SFSpeechRecognizer.authorizationStatus().rawValue])
for id in ["ru-RU","en-US","uk-UA"] {
 let recognizer = SFSpeechRecognizer(locale:Locale(identifier:id))
 line("SF",[id,"exists",recognizer != nil,"available",recognizer?.isAvailable ?? false,"onDevice",recognizer?.supportsOnDeviceRecognition ?? false])
}
line("SpeechTranscriber",["available",SpeechTranscriber.isAvailable,(await SpeechTranscriber.supportedLocales).map(\.identifier).sorted().joined(separator:" ")])
line("DictationTranscriber",["supported",(await DictationTranscriber.supportedLocales).map(\.identifier).sorted().joined(separator:" ")])
line("DictationTranscriber",["installed",(await DictationTranscriber.installedLocales).map(\.identifier).sorted().joined(separator:" ")])

let folder = CommandLine.arguments[1]
for (language,id) in [("ru","ru-RU"),("en","en-US")] {
 do {
  guard let locale = await DictationTranscriber.supportedLocale(equivalentTo:Locale(identifier:id)) else { line("RESULT",[id,"not supported"]);continue }
  let module = DictationTranscriber(locale:locale,preset:.longDictation)
  line("ASSETS",[id,await AssetInventory.status(forModules:[module])])
  let began = ContinuousClock.now
  if let request = try await AssetInventory.assetInstallationRequest(supporting:[module]) { try await request.downloadAndInstall() }
  line("ASSETS",[id,await AssetInventory.status(forModules:[module]),"after",seconds(began.duration(to:.now))])
  let names = try String(contentsOfFile:folder+"/"+language+".names",encoding:.utf8).split(separator:"\n").map(String.init)
  for name in names {
   let start = ContinuousClock.now
   do { let text = try await transcribe(folder+"/"+language+"/"+name,locale);line("HYP",[language,name,seconds(start.duration(to:.now)),text]) }
   catch { line("ERROR",[language,name,error]) }
  }
  for name in names.prefix(language == "ru" ? 8 : 3) { try await live(folder+"/"+language+"/"+name,locale) }
 } catch { line("ERROR",[id,error]) }
}
