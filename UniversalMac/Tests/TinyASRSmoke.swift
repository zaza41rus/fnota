import AppKit
import AVFoundation

/// Downloads the model as the app does, then recognizes macOS voices with the bundled helper.
@main struct TinyASRSmoke {
 @MainActor static func main() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-smoke-"+UUID().uuidString,isDirectory:true)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer { try? FileManager.default.removeItem(at:root) }
  let suite = "local.fnota.tinyasr-smoke"
  let store = ModelStore(root:root,preferences:UserDefaults(suiteName:suite)!)
  defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
  store.install(.tinyASR)
  while store.downloading { try await Task.sleep(for:.milliseconds(100)) }
  precondition(store.installed(.tinyASR) && store.selectedID == SpeechModel.tinyASR.id,store.status)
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
  let phrase = "Сегодня хорошая погода. После обеда мы пойдём гулять в парк."
  let russian = try await recognize(phrase,voice:"Milena",name:"russian").lowercased()
  precondition(russian.contains("погода") && russian.contains("парк"),russian)
  // Longer than the first minute, so audio also arrives in later parts.
  let long = try await recognize(Array(repeating:phrase+" Вечером приедут друзья, и мы вместе приготовим ужин.",count:12).joined(separator:" "),voice:"Milena",name:"long").lowercased()
  let count = long.components(separatedBy:"ужин").count-1
  precondition(count == 12,"\(count) of 12: \(long)")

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
  print("PASS TinyASR download, English, Russian, long recording, silence and missing model")
 }
}
