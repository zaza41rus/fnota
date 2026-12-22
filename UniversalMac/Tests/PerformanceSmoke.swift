import AVFoundation
func memory()->Int {
 var info=task_vm_info_data_t()
 var count=mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/4)
 let status=withUnsafeMutablePointer(to:&info) { ptr in ptr.withMemoryRebound(to:integer_t.self,capacity:Int(count)){ task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count) } }
 return status == KERN_SUCCESS ? Int(info.phys_footprint/1048576) : -1
}
@main struct PerformanceSmoke {
 static func main() async throws {
  let root=URL(fileURLWithPath:CommandLine.arguments[1])
  let url=URL(fileURLWithPath:"dist.noindex/probe.aiff")
  let model=SpeechModel.gigaAMV4RNNT
  print("start",memory())
  var previous:[String] = []
  for _ in 0..<3 {
   let start=Date()
   let live=LiveSpeechSession { _ in }
   for try await _ in live.prepare(model:model,folder:root.appendingPathComponent(model.id)) {}
   let ready=Date()
   let file=try AVAudioFile(forReading:url)
   let b=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:2048)!
   while file.framePosition<file.length { try file.read(into:b); live.accept(b) }
   let words=await live.finish()
   precondition(words.count>14 && words.last?.lowercased().contains("проверки")==true)
   precondition(previous.isEmpty || previous == words)
   previous = words
   print("live",words.count,"ready",ready.timeIntervalSince(start),"total",Date().timeIntervalSince(start),"MiB",memory())
  }
  print("post speech",memory())
  try await Task.sleep(for:.seconds(22)); print("after wait",memory())
  let offline=try await GigaAMEngine().transcribe(file:url,modelFolder:root.appendingPathComponent("gigaam-v4-ctc-int8"))
  print("batch",offline.count,memory())
  precondition(offline.lowercased().contains("русской речи"))
  let translator=LocalTranslationEngine(idleLimit:.milliseconds(350))
  let folder=URL(fileURLWithPath:CommandLine.arguments[2])
  for _ in 0..<2 {
   let start=Date()
   let output=try await translator.translate("The application works without the internet.",folder:folder)
   print(output,Date().timeIntervalSince(start),memory())
   precondition(output.lowercased().contains("интернет"))
  }
  try await Task.sleep(for:.milliseconds(850))
  let expired = await translator.emptyForTest()
  precondition(expired)
  let again = try await translator.translate("The application works without the internet.",folder:folder)
  precondition(again.contains("интернет"))
  print("PASS cache expiry + translation reload")
  await translator.unload()
  print("unloaded",memory())
  try await Task.sleep(for:.seconds(3)); print("after translation",memory())
 }
}
