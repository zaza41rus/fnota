import Foundation
import NaturalLanguage
#if SWIFT_PACKAGE
import NativeCore
#endif
protocol TranslationEngine:Sendable { func translate(_ text:String,folder:URL) async throws -> String }
actor LocalTranslationEngine:TranslationEngine {
 #if FNOTA_ISOLATED
 private var worker:InferenceProcess?
 var workerPID:pid_t? { worker?.pid }
 private var loadedFolder:URL?
 #else
 private var handle:UnsafeMutableRawPointer?
 private var bpe:BPETokenizer?
 private var loadedFolder:URL?
 private var cache:[String:String] = [:]
 private var cacheBytes = 0
 #endif
 private var lastUse = ContinuousClock.now
 private var retirement:Task<Void,Never>?
 private let idleLimit:Duration
 init(idleLimit:Duration = .seconds(20)) { self.idleLimit = idleLimit }
 private func markUsed() {
  lastUse = .now
  guard retirement == nil else { return }
  let limit = idleLimit
  retirement = Task { [weak self] in
   var delay = limit
   while !Task.isCancelled {
    do { try await Task.sleep(for:delay) } catch { return }
    guard let remaining = await self?.expireIfIdle() else { return }
    delay = remaining
   }
  }
 }
 private func expireIfIdle()->Duration? {
  guard !Task.isCancelled else { return nil }
  let remaining = idleLimit - lastUse.duration(to:.now)
  if remaining <= .zero { unload(); return nil }
  return remaining
 }
 #if FNOTA_ISOLATED
 func unload() {
  retirement?.cancel()
  retirement = nil
  worker?.stop()
  worker = nil
  loadedFolder = nil
 }
 func translate(_ text:String,folder:URL) async throws -> String {
  try Task.checkCancellation()
  if loadedFolder != folder || worker?.running != true {
   unload()
   worker = try InferenceProcess(.translation)
   loadedFolder = folder
  }
  guard let worker else { throw AppFailure.message("Cannot start translation") }
  do {
   let output = try worker.request(folder:folder,input:text)
   markUsed()
   return output
  } catch {
   unload()
   throw error
  }
 }
 #else
 func unload() { retirement?.cancel(); retirement=nil; cacheBytes=0; if let handle { UMDestroyTranslator(handle) }; handle = nil; bpe=nil; loadedFolder = nil; cache.removeAll() }
 func translate(_ text:String,folder:URL) async throws -> String {
  let model = folder.appendingPathComponent("model"); let spm = folder.appendingPathComponent("sentencepiece.model")
  guard FileManager.default.fileExists(atPath:model.appendingPathComponent("model.bin").path),(FileManager.default.fileExists(atPath:spm.path) || FileManager.default.fileExists(atPath:folder.appendingPathComponent("bpe.model").path)) else { unload(); throw AppFailure.message("Translation model not found or its disk is disconnected") }
  if loadedFolder != folder {
   unload()
   if FileManager.default.fileExists(atPath:spm.path) {
    handle = model.path.withCString { m in spm.path.withCString { s in UMCreateTranslator(m,s) } }
   } else {
    let info=try JSONSerialization.jsonObject(with:Data(contentsOf:folder.appendingPathComponent("metadata.json"))) as? [String:Any]
    bpe=try BPETokenizer(file:folder.appendingPathComponent("bpe.model"),source:info?["from_code"] as? String ?? "en",target:info?["to_code"] as? String ?? "en")
    handle=model.path.withCString { UMCreateTranslator($0,nil) }
   }
   guard handle != nil else { throw AppFailure.message("Could not load the translation model") }; loadedFolder = folder
  }
  defer { markUsed() }
  if let cached = cache[text] { return cached }
  guard let handle else { throw AppFailure.message("Model is not loaded") }
  let tokenizer = NLTokenizer(unit:.sentence)
  var joined = ""
  for line in InferenceChunks.lines(text) {
   var segments:[String] = []
   tokenizer.string = line.text
   tokenizer.enumerateTokens(in:line.text.startIndex..<line.text.endIndex) { range,_ in segments.append(String(line.text[range])); return true }
   if segments.isEmpty { joined += line.indent+line.text+line.ending;continue }
   var result:[String] = []
   for sentence in segments {
    try Task.checkCancellation()
    guard sentence.count <= 4000 else { throw AppFailure.message("Selection too long; select a smaller part") }
    let encoded=bpe?.encode(sentence).joined(separator:"\n") ?? sentence
    guard let raw = encoded.withCString({ bpe == nil ? UMTranslate(handle,$0) : UMTranslateTokens(handle,$0) }) else { throw AppFailure.message("Local translation failed") }
    let output=String(cString:raw)
    result.append(bpe?.decode(output.components(separatedBy:"\n")) ?? output); UMFree(raw)
    #if FNOTA_INFERENCE_HELPER
    try FileHandle.standardOutput.write(contentsOf:Data([32]))
    #endif
   }
   joined += line.indent+result.joined(separator:" ")+line.ending
  }
  let bytes = text.utf8.count + joined.utf8.count
  if bytes <= 128*1024 {
   if cache.count >= 1000 || cacheBytes + bytes > 2*1024*1024 {
    cache.removeAll(keepingCapacity:true); cacheBytes = 0
   }
   cache[text] = joined
   cacheBytes += bytes
  }
  return joined
 }
 #endif
}
