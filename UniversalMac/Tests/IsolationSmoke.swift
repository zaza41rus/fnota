import Foundation
import Darwin

@main struct IsolationSmoke {
 static func footprint()->Int {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/4)
  let rc = withUnsafeMutablePointer(to:&info) { p in
   p.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
    task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
   }
  }
  return rc == KERN_SUCCESS ? Int(info.phys_footprint/1048576) : -1
 }
 static func main() async throws {
  let args = CommandLine.arguments
  let batch = GigaAMEngine()
  let translator = LocalTranslationEngine(idleLimit:.seconds(1))
  let speech = URL(fileURLWithPath:args[1])
  let translation = URL(fileURLWithPath:args[2])
  let audio = URL(fileURLWithPath:args[3])
  let start = Date()
  print("initial MiB",footprint())
  let output = try await batch.transcribe(file:audio,modelFolder:speech)
  print("batch",output.count,Date().timeIntervalSince(start),"MiB",footprint())
  precondition(output.lowercased().contains("русской речи"))
  var results = [output]
  for text in ["The application works without the internet.", "Hello world! This is a test.\nThe house is red.", "He said: \"hello\". 🥕", "The application works without the internet."] {
   let translated = try await translator.translate(text,folder:translation)
   precondition(!translated.isEmpty)
   results.append(translated)
  }
  precondition(results[1] == results.last && results[1].contains("интернет"))
  #if FNOTA_ISOLATED
  let pid = await translator.workerPID!
  precondition(kill(pid,0)==0)
  #endif
  print("translated MiB",footprint())
  try await Task.sleep(for:.seconds(2))
  #if FNOTA_ISOLATED
  let retired = await translator.workerPID == nil
  precondition(retired && kill(pid,0) != 0)
  print("PASS actual worker exited on idle")
  #endif
  print("idle MiB",footprint())
  let reloaded = try await translator.translate("The application works without the internet.",folder:translation)
  precondition(reloaded == results[1])
  await translator.unload()
  try await Task.sleep(for:.milliseconds(300))
  print("unloaded MiB",footprint())
  try JSONEncoder().encode(results).write(to:URL(fileURLWithPath:args[4]))
 }
}
