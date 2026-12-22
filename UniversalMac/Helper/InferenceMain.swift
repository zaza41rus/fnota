import Foundation

@main enum InferenceMain {
 static func main() async {
  guard CommandLine.arguments.count == 2 else { return }
  let mode = CommandLine.arguments[1]
  guard mode == "batch" || mode == "translation" else { return }
  let recognizer = GigaAMEngine()
  let translator = LocalTranslationEngine()
  let encoder = JSONEncoder()
  while let line = readLine() {
   let reply:InferenceReply
   do {
    let request = try JSONDecoder().decode(InferenceRequest.self,from:Data(line.utf8))
    let folder = URL(fileURLWithPath:request.folder,isDirectory:true)
    let output:String
    if mode == "batch" {
     output = try await recognizer.transcribe(file:URL(fileURLWithPath:request.input),modelFolder:folder)
    } else {
     output = try await translator.translate(request.input,folder:folder)
    }
    reply = InferenceReply(output:output,error:nil)
   } catch {
    reply = InferenceReply(output:nil,error:error.localizedDescription)
   }
   do {
    var data = try encoder.encode(reply)
    data.append(10)
    try FileHandle.standardOutput.write(contentsOf:data)
   } catch { return }
   if mode == "batch" { return }
  }
  await translator.unload()
 }
}
