import Foundation
import Darwin

// The private channel carries paths and content, never command-line text or audio.
struct InferenceRequest: Codable {
 let folder:String
 let input:String
}
struct InferenceReply: Codable {
 let output:String?
 let error:String?
}

#if FNOTA_ISOLATED
// Owned by one actor. A worker handles only one request at a time. Cancellation
// tears down the channel so stale output cannot be used by the next request.
final class InferenceProcess {
 enum Kind:String {
  case batch, translation, tinyASR
  var executable:String { self == .tinyASR ? "fnota-tinyasr" : "fnota-inference" }
  /// The bundled program that recognizes a finished recording with this model.
  static func recognizing(_ modelFolder:URL)->Kind {
   SpeechModel.catalog.first { $0.id == modelFolder.lastPathComponent }?.architecture == .tinyASR ? .tinyASR : .batch
  }
 }
 private let process = Process()
 private let writer = Pipe()
 private let reader = Pipe()
 private var closed = false
 var running:Bool { !closed && process.isRunning }
 var pid:pid_t { process.processIdentifier }

 init(_ kind:Kind) throws {
  guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else {
   throw AppFailure.message("Cannot locate local inference helper")
  }
  process.executableURL = directory.appendingPathComponent(kind.executable)
  process.arguments = [kind.rawValue]
  process.standardInput = writer
  process.standardOutput = reader
  process.standardError = FileHandle.nullDevice
  let fd = writer.fileHandleForWriting.fileDescriptor
  guard fcntl(fd,F_SETNOSIGPIPE,1) != -1,
        fcntl(fd,F_SETFL,fcntl(fd,F_GETFL) | O_NONBLOCK) != -1 else {
   throw AppFailure.message("Cannot open local inference channel")
  }
  try process.run()
  try? writer.fileHandleForReading.close()
  try? reader.fileHandleForWriting.close()
 }

 func stop() {
  guard !closed else { return }
  closed = true
  try? writer.fileHandleForWriting.close()
  try? reader.fileHandleForReading.close()
  if process.isRunning { process.terminate() }
 }
 deinit { stop() }

 private func wait(_ fd:Int32,for event:Int16,until deadline:ContinuousClock.Instant) throws {
  var item = pollfd(fd:fd,events:event,revents:0)
  while ContinuousClock.now < deadline {
   try Task.checkCancellation()
   let rc = poll(&item,1,100)
   if rc < 0 && errno == EINTR { continue }
   if rc == 0 { continue }
   guard rc > 0,item.revents & event != 0 else {
    throw AppFailure.message("Local inference helper stopped unexpectedly")
   }
   return
  }
  throw AppFailure.message("Local inference timed out")
 }

 func request(folder:URL,input:String) throws -> String {
  try Task.checkCancellation()
  var payload = try JSONEncoder().encode(InferenceRequest(folder:folder.path,input:input))
  payload.append(10)
  let writeFD = writer.fileHandleForWriting.fileDescriptor
  let readFD = reader.fileHandleForReading.fileDescriptor
  var limit = ContinuousClock.now.advanced(by:.seconds(120))
  try payload.withUnsafeBytes { bytes in
   var sent = 0
   while sent < bytes.count {
    try wait(writeFD,for:Int16(POLLOUT),until:limit)
    let n = Darwin.write(writeFD,bytes.baseAddress!.advanced(by:sent),min(4096,bytes.count-sent))
    if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
    guard n > 0 else { throw AppFailure.message("Local inference channel closed") }
    sent += n
    limit = ContinuousClock.now.advanced(by:.seconds(120))
   }
  }
  var data = Data()
  var buffer = [UInt8](repeating:0,count:16384)
  while data.last != 10 {
   try wait(readFD,for:Int16(POLLIN),until:limit)
   let n = Darwin.read(readFD,&buffer,buffer.count)
   if n < 0 && errno == EINTR { continue }
   guard n > 0 else { throw AppFailure.message("Local inference returned no result") }
   // Progress is JSON whitespace, so a long recording is not subject
   // to a fixed total duration limit. Time out only on a stalled worker.
   limit = ContinuousClock.now.advanced(by:.seconds(120))
   if data.isEmpty && buffer.prefix(n).allSatisfy({ $0 == 32 }) { continue }
   data.append(contentsOf:buffer.prefix(n))
  }
  try Task.checkCancellation()
  let result = try JSONDecoder().decode(InferenceReply.self,from:data)
  guard let output = result.output else { throw AppFailure.message(result.error ?? "Local inference failed") }
  return output
 }
}
#endif
