import Foundation
import AVFoundation
#if SWIFT_PACKAGE
import NativeCore
#endif
protocol SpeechEngine: Sendable { func transcribe(file:URL,modelFolder:URL) async throws -> String }
actor GigaAMEngine: SpeechEngine {
 func transcribe(file:URL,modelFolder:URL) async throws -> String {
  #if FNOTA_ISOLATED
  try Task.checkCancellation()
  let worker = try InferenceProcess(.recognizing(modelFolder))
  defer { worker.stop() }
  return try worker.request(folder:modelFolder,input:file.path)
  #else
  let model = modelFolder.appendingPathComponent("model.onnx"); let tokens = modelFolder.appendingPathComponent("tokens.txt")
  guard FileManager.default.fileExists(atPath:model.path), FileManager.default.fileExists(atPath:tokens.path) else { throw AppFailure.message("Dictation model not installed or its disk is disconnected") }
  guard let descriptor=SpeechModel.catalog.first(where:{$0.id==modelFolder.lastPathComponent}) else { throw AppFailure.message("Unsupported speech model") }
  guard descriptor.dictationMode == .afterRecording else { throw AppFailure.message("Unsupported speech model") }
  for file in descriptor.files {
   guard FileManager.default.fileExists(atPath:modelFolder.appendingPathComponent(file.name).path) else { throw AppFailure.message("Dictation model not installed or its disk is disconnected") }
  }
  let input = try AVAudioFile(forReading:file)
  guard input.length >= AVAudioFramePosition(input.processingFormat.sampleRate * 0.1) else { throw AppFailure.message("Recording too short") }
  // Bound inference memory, not recording duration. Recordings remain on disk until release.
  let capacity = AVAudioFrameCount(input.processingFormat.sampleRate * 25)
  try Task.checkCancellation()
  guard let recognizer=modelFolder.path.withCString({ UMCreateSpeechRecognizer($0,descriptor.architecture.rawValue) }) else { throw AppFailure.message("Could not load the speech model; check compatibility and model files") }
  defer { UMDestroySpeechRecognizer(recognizer) }
  var output:[String] = []
  while input.framePosition < input.length {
   try Task.checkCancellation()
   let start = input.framePosition
   guard let buffer = AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:capacity) else { throw AppFailure.message("Not enough memory for audio") }
   try input.read(into:buffer,frameCount:capacity)
   guard buffer.frameLength > 0 else { break }
   guard let channels = buffer.floatChannelData else { throw AppFailure.message("PCM float audio required") }
   let count = Int(buffer.frameLength);let channelCount = Int(buffer.format.channelCount)
   if count < Int(buffer.format.sampleRate * 0.1) { break }
   var mono = [Float](repeating:0,count:count)
   for i in 0..<count { for c in 0..<channelCount { mono[i] += channels[c][i] / Float(channelCount) } }
   if input.framePosition < input.length {
    let split = InferenceChunks.quietSplit(mono,rate:buffer.format.sampleRate)
    mono.removeSubrange(split...)
    input.framePosition = start+AVAudioFramePosition(split)
   }
   let result=mono.withUnsafeBufferPointer { samples in
    UMTranscribeSpeech(recognizer,samples.baseAddress,Int32(samples.count),Int32(buffer.format.sampleRate))
   }
   guard let result else { throw AppFailure.message("Could not load the speech model; check compatibility and model files") }
   let text = String(cString:result).trimmingCharacters(in:.whitespacesAndNewlines);UMFree(result)
   if !text.isEmpty { output.append(text) }
   #if FNOTA_INFERENCE_HELPER
   try FileHandle.standardOutput.write(contentsOf:Data([32]))
   #endif
  }
  return output.joined(separator:" ")
  #endif
 }
}

// Only the serial recognition queue touches the worker and its idle slot.
// A pipe carries mono PCM and returns UTF-8. EOF or a timeout ends this session.
final class SpeechWorker: @unchecked Sendable {
 static let queue = DispatchQueue(label:"local.fnota.live-dictation",qos:.userInitiated)
 nonisolated(unsafe) private static var idle:SpeechWorker?
 private let process = Process()
 private let input = Pipe()
 private let output = Pipe()
 private let arguments:[String]
 private let signature:[Date?]
 private let timeout:TimeInterval = 15
 private init(arguments:[String],signature:[Date?]) {
  self.arguments = arguments
  self.signature = signature
 }
 private func close() {
  try? input.fileHandleForWriting.close()
  try? output.fileHandleForReading.close()
  if process.isRunning { process.terminate() }
 }
 deinit { close() }

 static func acquire(_ name:String = "fnota-speech-worker",options:[String] = [],paths:[String])->SpeechWorker? {
  let arguments = options+paths
  guard let executable = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(name),
        FileManager.default.isExecutableFile(atPath:executable.path) else { return nil }
  let signature = paths.map { try? URL(fileURLWithPath:$0).resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate }
  if let worker = idle {
   idle = nil
   if worker.arguments == arguments,worker.signature == signature,worker.process.isRunning,
      worker.request([],rate:0,finished:false,command:-1) != nil { return worker }
   worker.close()
  }
  return launch(executable,arguments:arguments,signature:signature)
 }

 /// A worker of its own for subtitles, which run alongside dictation.
 static func captions(folder:URL)->SpeechWorker? {
  guard let executable = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("fnota-tinyasr"),
        FileManager.default.isExecutableFile(atPath:executable.path) else { return nil }
  return launch(executable,arguments:["captions",folder.path],signature:[])
 }

 private static func launch(_ executable:URL,arguments:[String],signature:[Date?])->SpeechWorker? {
  let worker = SpeechWorker(arguments:arguments,signature:signature)
  worker.process.executableURL = executable
  worker.process.arguments = arguments
  worker.process.standardInput = worker.input
  worker.process.standardOutput = worker.output
  worker.process.standardError = FileHandle.nullDevice
  _ = fcntl(worker.input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
  do {
   try worker.process.run()
   try? worker.input.fileHandleForReading.close()
   try? worker.output.fileHandleForWriting.close()
   guard worker.response() != nil else { return nil }
   return worker
  } catch { return nil }
 }

 func park() {
  Self.idle = self
  // Drop the parent's descriptors too, even if there is no next recording.
  let token = UUID()
  lease = token
  Self.queue.asyncAfter(deadline:.now()+21) { [weak self] in
   if let self,self.lease == token,Self.idle === self { Self.idle = nil }
  }
 }
 /// Recognizes the finished recording again as a whole. The worker stays parked.
 func refine()->String? {
  guard Self.idle === self else { return nil }
  guard let text = request([],rate:0,finished:false,command:-2)?.1 else { Self.idle = nil;return nil }
  park()
  return text.isEmpty ? nil : text
 }
 private var lease = UUID()
 private func read(_ count:Int) -> Data? {
  var result = Data()
  let fd = output.fileHandleForReading
  let limit = ProcessInfo.processInfo.systemUptime + timeout
  while result.count < count {
   let left = limit - ProcessInfo.processInfo.systemUptime
   guard left > 0 else { return nil }
   var descriptor = pollfd(fd:fd.fileDescriptor,events:Int16(POLLIN),revents:0)
   let status = poll(&descriptor,1,Int32(left*1000))
   if status < 0 && errno == EINTR { continue }
   guard status > 0,let part = try? fd.read(upToCount:count-result.count),!part.isEmpty else { return nil }
   result.append(part)
  }
  return result
 }
 private func response()->(Int32,String)? {
  guard let header = read(8) else { return nil }
  let end = header.withUnsafeBytes { $0.loadUnaligned(as:Int32.self) }
  let size = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:4,as:Int32.self) }
  guard size >= 0,size <= 8*1024*1024,let bytes = read(Int(size)) else { return nil }
  return (end,String(decoding:bytes,as:UTF8.self))
 }
 func request(_ samples:[Float],rate:Int32,finished:Bool,command:Int32?=nil)->(Int32,String)? {
  guard process.isRunning,samples.count <= 1048576 else { return nil }
  let header:[Int32] = [command ?? Int32(samples.count),rate,finished ? 1 : 0]
  do {
   try header.withUnsafeBytes { try input.fileHandleForWriting.write(contentsOf:$0) }
   if !samples.isEmpty { try samples.withUnsafeBytes { try input.fileHandleForWriting.write(contentsOf:$0) } }
   return response()
  } catch { return nil }
 }
}

protocol LiveSession:AnyObject,Sendable {
 var interrupted:Bool { get }
 func accept(_ buffer:AVAudioPCMBuffer)
 func finish() async -> [String]
 /// After finish: a more accurate text of the whole recording, if the model can provide one.
 func refine() async -> String?
}
extension LiveSession { func refine() async -> String? { nil } }

/// A session owns the native stream on a single queue. The microphone tap submits
/// owned samples, and finish is enqueued after the tap has been removed.
final class LiveSpeechSession: LiveSession, @unchecked Sendable {
 private let queue = SpeechWorker.queue
 private var worker:SpeechWorker?
 private weak var refiner:SpeechWorker?
 private var refines = false
 private(set) var interrupted = false
 private var stream:UnsafeMutableRawPointer?
 private var completed:[String] = []
 private var emitted:[String] = []
 private var publishedCount = 0
 private var sampleRate:Int32?
 private var padsOnFinish = false
 private let onUpdate:@Sendable ([String]) -> Void

 init(onUpdate:@escaping @Sendable ([String]) -> Void) { self.onUpdate = onUpdate }
 deinit { if let stream { UMDestroyLiveSpeech(stream) } }

 func prepare(model:SpeechModel,folder:URL,insertion:TinyASRInsertion = .words) -> AsyncThrowingStream<Void,Error> {
  let (ready,continuation) = AsyncThrowingStream<Void,Error>.makeStream()
  queue.async {
   guard model.dictationMode == .live || (model.architecture == .tinyASR && insertion != .afterRecording),
         model.files.allSatisfy({ $0.optional || FileManager.default.isReadableFile(atPath:folder.appendingPathComponent($0.name).path) }) else {
    continuation.finish(throwing:AppFailure.message("Could not load the live dictation model"))
    return
   }
   if model.architecture == .tinyASR {
    self.refines = true
    self.worker = SpeechWorker.acquire("fnota-tinyasr",options:["live",insertion.rawValue],paths:[folder.path])
    if self.worker != nil { continuation.yield(()); continuation.finish() }
    else { continuation.finish(throwing:AppFailure.message("Could not load the live dictation model")) }
    return
   }
   self.padsOnFinish = model.id == SpeechModel.tOne.id
   let files = self.padsOnFinish ? ["model.onnx","tokens.txt"] :
    ["v4_rnnt_640ms_stream_step.int8.onnx","v4_rnnt_640ms_e2e_decoder.onnx","v4_rnnt_640ms_e2e_joint.onnx","tokens.e2e.txt"]
   self.worker = SpeechWorker.acquire(paths:files.map { folder.appendingPathComponent($0).path })
   if self.worker != nil {
    continuation.yield(()); continuation.finish()
    return
   }
   // Preserve the standalone engine for builds without the optional helper.
   if self.padsOnFinish {
    self.stream = folder.appendingPathComponent("model.onnx").path.withCString { modelPath in
     folder.appendingPathComponent("tokens.txt").path.withCString { UMCreateTOneStream(modelPath,$0) }
    }
   } else {
    self.stream = folder.appendingPathComponent("v4_rnnt_640ms_stream_step.int8.onnx").path.withCString { encoder in
     folder.appendingPathComponent("v4_rnnt_640ms_e2e_decoder.onnx").path.withCString { decoder in
      folder.appendingPathComponent("v4_rnnt_640ms_e2e_joint.onnx").path.withCString { joiner in
       folder.appendingPathComponent("tokens.e2e.txt").path.withCString { UMCreateGigaAMV4Stream(encoder,decoder,joiner,$0) }
      }
     }
    }
   }
   if self.stream != nil { continuation.yield(()); continuation.finish() }
   else { continuation.finish(throwing:AppFailure.message("Could not load the live dictation model")) }
  }
  return ready
 }

 func accept(_ buffer:AVAudioPCMBuffer) {
  guard let channels = buffer.floatChannelData,buffer.frameLength > 0 else { return }
  let channelCount = Int(buffer.format.channelCount)
  let rate = Int32(buffer.format.sampleRate.rounded())
  let samples:[Float]
  if channelCount == 1 {
   samples = Array(UnsafeBufferPointer(start:channels[0],count:Int(buffer.frameLength)))
  } else {
   var mono = [Float](repeating:0,count:Int(buffer.frameLength))
   for channel in 0..<channelCount {
    for index in mono.indices { mono[index] += channels[channel][index] / Float(channelCount) }
   }
   samples = mono
  }
  queue.async {
   self.sampleRate = rate
   self.decode(samples,rate:rate,finished:false)
   let count = self.completed.count + self.emitted.count
   if count > self.publishedCount {
    self.publishedCount = count
    self.onUpdate(self.completed + self.emitted)
   }
  }
 }

 func finish() async -> [String] {
  await withCheckedContinuation { continuation in
   queue.async {
    if let rate = self.sampleRate {
     self.decode([Float](repeating:0,count:self.padsOnFinish ? Int(rate) : 0),rate:rate,finished:true)
    }
    if let stream = self.stream { UMDestroyLiveSpeech(stream); self.stream = nil }
    if self.sampleRate != nil && !self.interrupted {
     self.worker?.park()
     if self.refines { self.refiner = self.worker }
    }
    self.worker = nil
    continuation.resume(returning:self.completed + self.emitted)
   }
  }
 }

 func refine() async -> String? {
  await withCheckedContinuation { continuation in
   queue.async { continuation.resume(returning:self.refiner?.refine()) }
  }
 }

 private func decode(_ samples:[Float],rate:Int32,finished:Bool) {
  var endpoint:Int32 = 0
  let text:String
  if let worker {
   guard let response = worker.request(samples,rate:rate,finished:finished) else {
    interrupted = true
    self.worker = nil
    return
   }
   endpoint = response.0
   text = response.1
  } else if let stream {
   let result = samples.withUnsafeBufferPointer {
    UMDecodeLiveSpeech(stream,$0.baseAddress,Int32($0.count),rate,finished ? 1 : 0,&endpoint)
   }
   if let result { text = String(cString:result); UMFree(result) } else { text = "" }
  } else { return }
  let words = text.split(whereSeparator: \.isWhitespace).map(String.init)

  // A following word establishes the boundary in cumulative output.
  // Keep the word currently being decoded provisional.
  let stable = endpoint != 0 ? words.count : max(0,words.count - 1)
  if stable > emitted.count {
   let extensionWords = words[emitted.count..<stable]
   emitted.append(contentsOf:extensionWords)
  }
  if endpoint != 0 {
   completed.append(contentsOf:emitted)
   emitted.removeAll()
  }
 }
}
