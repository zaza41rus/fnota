import AVFoundation
import Speech

/// The on-device models behind macOS Dictation. macOS downloads and stores them.
enum AppleSpeech {
 static func transcriber(_ locale:String)->DictationTranscriber {
  DictationTranscriber(locale:Locale(identifier:locale),contentHints:[],transcriptionOptions:[.punctuation],
                       reportingOptions:[.volatileResults,.frequentFinalization],attributeOptions:[])
 }
 static func locales() async -> [String] { await DictationTranscriber.supportedLocales.map(\.identifier).sorted() }
 static func installed(_ locale:String) async -> Bool { await AssetInventory.status(forModules:[transcriber(locale)]) == .installed }
 static func install(_ locale:String,progress:@escaping @MainActor (Double)->Void) async throws {
  guard let request = try await AssetInventory.assetInstallationRequest(supporting:[transcriber(locale)]) else { return }
  let ticker = Task { @MainActor in
   while !Task.isCancelled {
    progress(request.progress.fractionCompleted)
    try? await Task.sleep(for:.milliseconds(200))
   }
  }
  defer { ticker.cancel() }
  try await request.downloadAndInstall()
 }
 /// Russian when it is among the macOS languages, otherwise the first language Apple supports.
 static func defaultLocale(_ preferred:[String] = Locale.preferredLanguages)->String {
  let known = ["en_US","en_GB","en_AU","en_CA","en_IN","es_ES","es_MX","es_US","de_DE","fr_FR","it_IT","ja_JP","ko_KR","pt_BR","tr_TR","ar_SA","zh_CN","zh_HK","yue_CN"]
  let languages = preferred.map { Locale(identifier:$0) }
  if languages.contains(where:{ $0.language.languageCode?.identifier == "ru" }) { return "ru_RU" }
  for locale in languages {
   guard let language = locale.language.languageCode?.identifier else { continue }
   let exact = language+"_"+(locale.region?.identifier ?? "")
   if known.contains(exact) { return exact }
   if let close = known.first(where:{ $0.hasPrefix(language+"_") }) { return close }
  }
  return "en_US"
 }
}

/// Turns changing results into words that only get added, because inserted text cannot be edited.
struct SettledWords {
 private(set) var words:[String] = []
 private var open = 0
 private var previous:[String] = []
 private var phraseEnd:Double?
 private static func letters(_ word:String)->String { word.lowercased().filter { $0.isLetter || $0.isNumber } }

 mutating func add(_ text:String,start:Double,end:Double,final:Bool) {
  let next = text.split(whereSeparator:\.isWhitespace).map(String.init).filter { $0 == "—" || !Self.letters($0).isEmpty }
  if final {
   var from = open
   // Recognition may have joined or split a word since the last insertion.
   if open > 0,let last = words.last {
    from = [open,open-1,open+1,open-2,open+2].first {
     $0 > 0 && $0 <= next.count && Self.letters(next[$0-1]) == Self.letters(last)
    } ?? open
   }
   words += next.dropFirst(from)
   open = 0
   previous = []
   phraseEnd = nil
   return
  }
  // A later phrase waits until the current one is final.
  if let phraseEnd,start >= phraseEnd { return }
  phraseEnd = end
  // A word is settled once two more follow it and two results in a row agree.
  var stable = 0
  while stable < min(previous.count,next.count-2),previous[stable] == next[stable] { stable += 1 }
  if stable > open {
   words += next[open..<stable]
   open = stable
  }
  previous = next
 }
}

final class AppleLiveSession: LiveSession, @unchecked Sendable {
 private struct Chunk:Sendable { let samples:[Float];let rate:Double }
 private let onUpdate:@Sendable ([String])->Void
 private let chunks:AsyncStream<Chunk>
 private let input:AsyncStream<Chunk>.Continuation
 private let lock = NSLock()
 private var settled = SettledWords()
 private var failed = false
 private var analyzer:SpeechAnalyzer?
 private var work:Task<Void,Never>?

 init(onUpdate:@escaping @Sendable ([String])->Void) {
  self.onUpdate = onUpdate
  (chunks,input) = AsyncStream<Chunk>.makeStream()
 }
 var interrupted:Bool { lock.withLock { failed } }

 func prepare(locale:String)->AsyncThrowingStream<Void,Error> {
  let (ready,started) = AsyncThrowingStream<Void,Error>.makeStream()
  let task = Task {
   do { try await run(locale,started:started) }
   catch {
    lock.withLock { failed = true }
    started.finish(throwing:error)
   }
  }
  lock.withLock { work = task }
  return ready
 }
 private func run(_ locale:String,started:AsyncThrowingStream<Void,Error>.Continuation) async throws {
  let module = AppleSpeech.transcriber(locale)
  let analyzer = SpeechAnalyzer(modules:[module])
  lock.withLock { self.analyzer = analyzer }
  guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module]) else {
   throw AppFailure.message("Could not load the live dictation model")
  }
  try await analyzer.prepareToAnalyze(in:format)
  let (stream,feed) = AsyncStream<AnalyzerInput>.makeStream()
  let reader = Task {
   for try await result in module.results {
    let words = lock.withLock {
     settled.add(String(result.text.characters),start:result.range.start.seconds,end:result.range.end.seconds,final:result.isFinal)
     return settled.words
    }
    if !words.isEmpty { onUpdate(words) }
   }
  }
  defer { reader.cancel() }
  try await analyzer.start(inputSequence:stream)
  started.finish()
  var adapter:FormatAdapter?
  var rate = 0.0
  for await chunk in chunks {
   guard let source = AVAudioFormat(standardFormatWithSampleRate:chunk.rate,channels:1),
         let buffer = AVAudioPCMBuffer(pcmFormat:source,frameCapacity:AVAudioFrameCount(chunk.samples.count)) else { continue }
   if adapter == nil || rate != chunk.rate { adapter = FormatAdapter(from:source,to:format);rate = chunk.rate }
   buffer.frameLength = AVAudioFrameCount(chunk.samples.count)
   chunk.samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from:$0.baseAddress!,count:$0.count) }
   if let converted = adapter?.convert(buffer) { feed.yield(AnalyzerInput(buffer:converted)) }
  }
  feed.finish()
  try await analyzer.finalizeAndFinishThroughEndOfInput()
  try await reader.value
 }

 func accept(_ buffer:AVAudioPCMBuffer) {
  guard let channels = buffer.floatChannelData,buffer.frameLength > 0 else { return }
  input.yield(Chunk(samples:Array(UnsafeBufferPointer(start:channels[0],count:Int(buffer.frameLength))),rate:buffer.format.sampleRate))
 }
 func finish() async -> [String] {
  // The converter holds back a few samples; silence pushes out the end of the last word.
  input.yield(Chunk(samples:[Float](repeating:0,count:4800),rate:48000))
  input.finish()
  let (work,analyzer) = lock.withLock { (self.work,self.analyzer) }
  let watchdog = Task {
   try await Task.sleep(for:.seconds(10))
   lock.withLock { failed = true }
   work?.cancel()
   await analyzer?.cancelAndFinishNow()
  }
  await work?.value
  watchdog.cancel()
  return lock.withLock { settled.words }
 }
}
