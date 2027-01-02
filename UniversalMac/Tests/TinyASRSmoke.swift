import AppKit
import AVFoundation

private final class UpdateLog:@unchecked Sendable {
 private let lock = NSLock()
 private var list:[(Duration,Int)] = []
 func add(_ words:[String],at time:Duration) { lock.withLock { list.append((time,words.count)) } }
 var entries:[(Duration,Int)] { lock.withLock { list } }
}

/// Downloads the model as the app does, then recognizes macOS voices with the bundled helper.
@main struct TinyASRSmoke {
 @MainActor static func main() async throws {
  setvbuf(stdout,nil,_IOLBF,0)
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-smoke-"+UUID().uuidString,isDirectory:true)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer { try? FileManager.default.removeItem(at:root) }
  let suite = "local.fnota.tinyasr-smoke"
  let store = ModelStore(root:root,preferences:UserDefaults(suiteName:suite)!)
  defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
  // A failed download must say why, next to the model.
  let missing = SpeechModel(id:"missing",title:"Missing",license:"",source:"",files:[ModelFile(name:"a",remote:"https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/missing",sha256:"",bytes:1)])
  precondition(store.selected.id == SpeechModel.apple.id && store.tinyASRInsertion == .words,"new installations start with Apple Dictation")
  store.install(missing);await store.task?.value
  precondition(!store.downloading && store.activeID == nil && store.failures["missing"]?.contains("HTTP 404") == true,"\(store.failures)")
  store.install(.tinyASR)
  var steps = Set<Int64>()
  while store.downloading {
   precondition(store.activeID == SpeechModel.tinyASR.id)
   steps.insert(store.received)
   try await Task.sleep(for:.milliseconds(20))
  }
  let fileEnds = Set(SpeechModel.tinyASR.files.reduce(into:[Int64(0)]) { $0.append($0.last!+$1.bytes) })
  print("Download progress steps:",steps.count)
  precondition(!steps.subtracting(fileEnds).isEmpty,"no progress inside a file: \(steps)")
  precondition(store.installed(.tinyASR) && store.selectedID == SpeechModel.tinyASR.id,"\(store.failures) \(store.status)")
  // A copy from before the English model keeps working, and an update adds only that file.
  precondition(!store.outdated(.tinyASR))
  let englishModel = store.folder(.tinyASR).appendingPathComponent("en.tzf.gz")
  try FileManager.default.removeItem(at:englishModel)
  store.revision += 1
  precondition(store.installed(.tinyASR) && store.outdated(.tinyASR),"old copy must stay usable")
  let shared = try await recognize("The weather is nice today. We are going to the park after lunch.",voice:"Samantha",name:"shared").lowercased()
  precondition(shared.contains("weather") && shared.contains("park"),shared)
  store.selectedID = SpeechModel.gigaAM.id
  store.install(.tinyASR);await store.task?.value
  precondition(!store.outdated(.tinyASR) && store.selectedID == SpeechModel.gigaAM.id,"\(store.failures) \(store.status)")
  let digest = try ModelStore.hash(englishModel)
  precondition(digest == SpeechModel.tinyASR.files.first { $0.optional }!.sha256)
  let names = try FileManager.default.contentsOfDirectory(atPath:store.folder(.tinyASR).path)
  precondition(Set(names) == Set(SpeechModel.tinyASR.files.map(\.name)),"\(names)")
  store.selectedID = SpeechModel.tinyASR.id
  precondition(store.dictationMode(.tinyASR) == .live && store.dictationMode(.gigaAM) == .afterRecording && store.dictationMode(.gigaAMV4RNNT) == .live)
  precondition(SpeechModel.tinyASR.dictationMode == .afterRecording)
  precondition(InferenceProcess.Kind.recognizing(store.folder(.tinyASR)) == .tinyASR && InferenceProcess.Kind.recognizing(store.folder(.gigaAM)) == .batch)

  func recognize(_ text:String,voice:String,name:String) async throws -> String {
   let audio = root.appendingPathComponent(name+".aiff")
   let say = Process()
   say.executableURL = URL(fileURLWithPath:"/usr/bin/say")
   say.arguments = ["-v",voice,"-o",audio.path,text]
   try say.run();say.waitUntilExit()
   precondition(say.terminationStatus == 0,"no \(voice) voice")
   let file = try AVAudioFile(forReading:audio),length = Double(file.length)/file.processingFormat.sampleRate
   let started = ContinuousClock.now
   let worker = try InferenceProcess(.recognizing(store.folder(.tinyASR)))
   defer { worker.stop() }
   let result = try worker.request(folder:store.folder(.tinyASR),input:audio.path)
   print(String(format:"%@: %.1f s of audio",name,length),"in",started.duration(to:.now),"→",result)
   return result
  }
  let english = try await recognize("The weather is nice today. We are going to the park after lunch.",voice:"Samantha",name:"english").lowercased()
  precondition(english.contains("weather") && english.contains("park"),english)
  _ = try await recognize("Сегодня хорошая погода. После обеда мы пойдём гулять в парк. Вечером приедут друзья, и мы вместе приготовим ужин. А завтра надо рано встать и поехать на работу.",voice:"Milena",name:"live")
  let phrase = "Сегодня хорошая погода. После обеда мы пойдём гулять в парк."
  let russian = try await recognize(phrase,voice:"Milena",name:"russian").lowercased()
  precondition(russian.contains("погода") && russian.contains("парк"),russian)
  // Longer than the first minute, so audio also arrives in later parts.
  let long = try await recognize(Array(repeating:phrase+" Вечером приедут друзья, и мы вместе приготовим ужин.",count:12).joined(separator:" "),voice:"Milena",name:"long").lowercased()
  let count = long.components(separatedBy:"ужин").count-1
  precondition(count == 12,"\(count) of 12: \(long)")

  // Live: the same recording at the speed of speech, as the microphone delivers it.
  let russianWords = ["погода","ужин","завтра"],englishWords = ["weather","park"]
  for (name,insertion,expected) in [("live",TinyASRInsertion.sentences,russianWords),("live",.words,russianWords),("english",.words,englishWords),("live",.words,russianWords)] {
   let spoken = try AVAudioFile(forReading:root.appendingPathComponent(name+".aiff"))
   let whole = AVAudioPCMBuffer(pcmFormat:spoken.processingFormat,frameCapacity:AVAudioFrameCount(spoken.length))!
   try spoken.read(into:whole)
   let began = ContinuousClock.now
   let log = UpdateLog()
   let live = LiveSpeechSession { words in log.add(words,at:began.duration(to:.now)) }
   for try await _ in live.prepare(model:.tinyASR,folder:store.folder(.tinyASR),insertion:insertion) {}
   let loaded = began.duration(to:.now)
   let step = AVAudioFrameCount(whole.format.sampleRate/10)
   var offset:AVAudioFrameCount = 0
   let speaking = ContinuousClock.now
   var index = 0
   while offset < whole.frameLength {
    let count = min(step,whole.frameLength-offset)
    let part = AVAudioPCMBuffer(pcmFormat:whole.format,frameCapacity:count)!
    part.frameLength = count
    part.floatChannelData![0].update(from:whole.floatChannelData![0]+Int(offset),count:Int(count))
    live.accept(part)
    offset += count;index += 1
    try await Task.sleep(until:speaking.advanced(by:.milliseconds(100*index)))
   }
   let released = ContinuousClock.now
   let words = await live.finish()
   let text = words.joined(separator:" ").lowercased()
   print("live",name,insertion.rawValue,"loaded in",loaded,"finished in",released.duration(to:.now),"→",words.joined(separator:" "))
   for (at,count) in log.entries { print("  \(at): \(count) words") }
   precondition(!live.interrupted && expected.allSatisfy { text.components(separatedBy:$0).count == 2 },text)
   // The second pass hears the same recording as a whole.
   let refining = ContinuousClock.now
   let better = await live.refine()
   print("  corrected in",refining.duration(to:.now),"→",better ?? "nothing")
   precondition(better.map { full in expected.allSatisfy { full.lowercased().contains($0) } } == true,"\(better ?? "nil")")
   let plain = words.map { $0.lowercased().filter(\.isLetter) }
   precondition(!zip(plain,plain.dropFirst()).contains { $0 == $1 },"repeated word: \(text)")
   precondition(log.entries.count >= (insertion == .words && name == "live" ? 4 : 1),"not live: \(log.entries)")
  }

  // Subtitles: another language in the same stream, and the speed of recognition.
  let captions = SpeechWorker.captions(folder:store.folder(.tinyASR))!
  var caption = CaptionText(),sentences:[String] = [],heard:[String] = [],clock = 0.0
  let captionsBegan = ContinuousClock.now
  for name in ["english","live","english","english"] {
   let spoken = try AVAudioFile(forReading:root.appendingPathComponent(name+".aiff"))
   let whole = AVAudioPCMBuffer(pcmFormat:spoken.processingFormat,frameCapacity:AVAudioFrameCount(spoken.length))!
   try spoken.read(into:whole)
   let rate = whole.format.sampleRate,step = Int(rate*0.3)
   let samples = Array(UnsafeBufferPointer(start:whole.floatChannelData![0],count:Int(whole.frameLength)))+[Float](repeating:0,count:Int(rate*2))
   for start in stride(from:0,to:samples.count,by:step) {
    let part = Array(samples[start..<min(samples.count,start+step)])
    clock += Double(part.count)/rate
    let reply = captions.request(part,rate:Int32(rate),finished:false)!.1
    let update = try JSONDecoder().decode(CaptionUpdate.self,from:Data(reply.utf8))
    sentences += caption.add(update,now:clock)
    if heard.last != update.language,!update.language.isEmpty { heard.append(update.language) }
   }
  }
  print("captions:",clock,"s of audio in",captionsBegan.duration(to:.now),heard,sentences)
  precondition(heard.first == "en" && heard.contains("ru") && sentences.count >= 6,"\(heard) \(sentences)")
  precondition(sentences.contains { $0.lowercased().contains("weather") } && sentences.contains { $0.lowercased().contains("ужин") })

  // Needs macOS permission, which a test machine may not have, so this only reports.
  do {
   let audio = SystemAudio()
   let rate = try await audio.start()
   let say = Process()
   say.executableURL = URL(fileURLWithPath:"/usr/bin/say")
   say.arguments = ["testing the sound of this Mac"]
   try say.run()
   try await Task.sleep(for:.seconds(4))
   print("system audio: rate",rate,"samples",audio.take().count,"sound",audio.heard,"playing",SystemAudio.playing())
   audio.stop()
  } catch { print("system audio unavailable:",error) }

  let silence = root.appendingPathComponent("silence.caf")
  let format = AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
  let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:88200)!
  buffer.frameLength = 88200
  do { let file = try AVAudioFile(forWriting:silence,settings:format.settings);try file.write(from:buffer) }
  let worker = try InferenceProcess(.tinyASR)
  let empty = try worker.request(folder:store.folder(.tinyASR),input:silence.path)
  precondition(empty.isEmpty,empty)
  do { _ = try worker.request(folder:root,input:silence.path);preconditionFailure("missing model accepted") } catch {}
  worker.stop()
  print("PASS TinyASR download progress and errors, live sentences and words, English, Russian, long recording, silence and missing model")
 }
}
