import Foundation
import Darwin

@main struct IsolationRecoverySmoke {
 static func main() async throws {
  let args = CommandLine.arguments
  let speech = URL(fileURLWithPath:args[1])
  let folder = URL(fileURLWithPath:args[2])
  let audio = URL(fileURLWithPath:args[3])
  let batch = GigaAMEngine()
  let a = LocalTranslationEngine(), b = LocalTranslationEngine()
  let phrase = "The application works without the internet."
  async let first = a.translate(phrase,folder:folder)
  async let second = b.translate(phrase,folder:folder)
  let outputs = try await (first,second)
  precondition(outputs.0 == outputs.1 && outputs.0.contains("интернет"))
  let pidA = await a.workerPID!, pidB = await b.workerPID!
  precondition(pidA != pidB)
  await a.unload()
  try await Task.sleep(for:.milliseconds(300))
  precondition(kill(pidA,0) != 0 && kill(pidB,0) == 0)
  print("PASS two independent translators and selective unload")
  // Simulate failure only in the disposable child of this test.
  precondition(kill(pidB,SIGTERM) == 0)
  try await Task.sleep(for:.milliseconds(400))
  let recovered = try await b.translate(phrase,folder:folder)
  let newPID = await b.workerPID
  precondition(newPID != pidB && recovered == outputs.0)
  await b.unload()
  print("PASS restart on next request after helper termination")
  do {
   _ = try await a.translate(phrase,folder:folder.appendingPathComponent("nonexistent"))
   fatalError("missing model accepted")
  } catch { print("PASS missing model rejected") }
  let cancel = Task.detached { try await batch.transcribe(file:audio,modelFolder:speech) }
  try await Task.sleep(for:.milliseconds(100))
  cancel.cancel()
  do { _ = try await cancel.value; fatalError("cancel ignored") }
  catch is CancellationError { print("PASS batch cancellation") }
  let result = try await batch.transcribe(file:audio,modelFolder:speech)
  precondition(result.lowercased().contains("русской речи"))
  let many = Task.detached { try await a.translate(String(repeating:phrase+" ",count:2500),folder:folder) }
  try await Task.sleep(for:.milliseconds(120))
  many.cancel()
  do { _ = try await many.value; fatalError("cancel ignored") }
  catch is CancellationError { print("PASS translation cancellation") }
  let after = try await a.translate(phrase,folder:folder)
  precondition(after == outputs.0)
  await a.unload()
  print("PASS next batch and translation after cancellation")
 }
}
