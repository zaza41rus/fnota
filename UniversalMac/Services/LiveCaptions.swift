import Foundation
import Observation

/// Recognizes on its own queue, so subtitles never wait for dictation or hold it up.
private final class CaptionRecognizer: @unchecked Sendable {
 private let queue = DispatchQueue(label:"local.fnota.captions",qos:.userInitiated)
 private let folder:URL
 private var worker:SpeechWorker?
 init(_ folder:URL) { self.folder = folder }
 func open() async -> Bool {
  await withCheckedContinuation { continuation in
   queue.async {
    self.worker = nil
    self.worker = SpeechWorker.captions(folder:self.folder)
    continuation.resume(returning:self.worker != nil)
   }
  }
 }
 func add(_ samples:[Float],rate:Double) async -> CaptionUpdate? {
  await withCheckedContinuation { continuation in
   queue.async {
    let reply = self.worker?.request(samples,rate:Int32(rate.rounded()),finished:false)?.1
    continuation.resume(returning:reply.flatMap { try? JSONDecoder().decode(CaptionUpdate.self,from:Data($0.utf8)) })
   }
  }
 }
}

/// Subtitles for anything this Mac plays, translated when a model for the language is installed.
@MainActor @Observable final class LiveCaptions {
 private(set) var running = false
 /// Translation models from the spoken language, empty to show the speech itself.
 @ObservationIgnored var route:(_ language:String)->[URL] = { _ in [] }
 @ObservationIgnored var paused:()->Bool = { false }
 @ObservationIgnored var onProblem:(String)->Void = { _ in }
 @ObservationIgnored private var task:Task<Void,Never>?
 @ObservationIgnored private let strip = CaptionStrip()
 @ObservationIgnored private let translators = [LocalTranslationEngine(idleLimit:.seconds(60)),LocalTranslationEngine(idleLimit:.seconds(60))]
 @ObservationIgnored private var translation:Task<Void,Never>?
 @ObservationIgnored private var translated:[String] = []

 func start(folder:URL) {
  guard !running else { return }
  running = true
  let previous = task
  task = Task { [weak self] in
   await previous?.value
   guard !Task.isCancelled else { return }
   await self?.run(folder)
  }
 }
 func stop() {
  running = false
  task?.cancel()
  translation?.cancel()
  strip.close()
 }

 private func run(_ folder:URL) async {
  let audio = SystemAudio(),recognizer = CaptionRecognizer(folder)
  translated = []
  strip.show([L("Listening…")])
  do {
   guard await recognizer.open() else { throw AppFailure.message("Could not load the live dictation model") }
   try await listen(audio,recognizer)
  } catch is CancellationError {
  } catch { onProblem(error.localizedDescription) }
  audio.stop()
  translation?.cancel()
  await translation?.value
  translation = nil
  for translator in translators { await translator.unload() }
  if !Task.isCancelled { stop() }
 }

 private func listen(_ audio:SystemAudio,_ recognizer:CaptionRecognizer) async throws {
  var output = SystemAudio.outputDevice()
  var rate = try await audio.start()
  var text = CaptionText()
  var silence = 0.0
  let began = ProcessInfo.processInfo.systemUptime
  var checkedAccess = false
  var loop = 0
  while true {
   try await Task.sleep(for:.milliseconds(300))
   loop += 1
   if loop % 4 == 0 {
    // Headphones were connected or removed.
    let current = SystemAudio.outputDevice()
    if current != output {
     output = current
     let changed = try await audio.start()
     if changed != rate {
      rate = changed
      guard await recognizer.open() else { throw AppFailure.message("Could not load the live dictation model") }
     }
    }
   }
   if !checkedAccess,ProcessInfo.processInfo.systemUptime-began > 10 {
    if audio.heard { checkedAccess = true }
    else if SystemAudio.playing() {
     checkedAccess = true
     onProblem("No sound is coming through. Allow fnota to record system audio in System Settings → Privacy & Security → Screen & System Audio Recording.")
    }
   }
   var samples = audio.take()
   // Dictation mutes the Mac and needs the processor more.
   if paused() { continue }
   if samples.isEmpty { samples = [Float](repeating:0,count:Int(rate*0.3)) }
   silence = samples.contains { $0 != 0 } ? 0 : silence+Double(samples.count)/rate
   // A few quiet seconds end the last sentence; after that there is nothing to recognize.
   if silence > 4 { continue }
   guard let update = await recognizer.add(samples,rate:rate) else {
    try Task.checkCancellation()
    throw AppFailure.message("Recognition stopped. Turn subtitles on again.")
   }
   try Task.checkCancellation()
   let before = text.text
   let finished = text.add(update,now:ProcessInfo.processInfo.systemUptime)
   let folders = text.language.isEmpty ? [] : route(text.language)
   if folders.isEmpty {
    if text.text != before { strip.show([text.text]) }
   } else {
    for sentence in finished { translate(sentence,folders) }
   }
  }
 }

 /// Sentences are translated one after another and keep their order.
 private func translate(_ sentence:String,_ folders:[URL]) {
  let previous = translation
  translation = Task { [weak self] in
   await previous?.value
   guard let self,!Task.isCancelled else { return }
   var result = sentence
   do {
    for (translator,folder) in zip(self.translators,folders) { result = try await translator.translate(result,folder:folder) }
   } catch { result = sentence }
   guard !Task.isCancelled,self.running else { return }
   self.translated = Array((self.translated+[result]).suffix(4))
   self.strip.show(self.translated,lines:3,seconds:9)
  }
 }
}
