@main struct InferenceChunksSmoke {
 static func main() {
  // Speech with one short pause: the cut lands inside the pause.
  let rate = 16000.0
  var audio = (0..<Int(rate*25)).map { Float($0%7)/14 }
  for index in Int(rate*20)..<Int(rate*20.4) { audio[index] = 0 }
  let split = InferenceChunks.quietSplit(audio,rate:rate)
  precondition(split > Int(rate*20) && split < Int(rate*20.4))
  // A pause long before the end is out of reach, and progress is always made.
  let steady = [Float](repeating:0.3,count:Int(rate*25))
  precondition(InferenceChunks.quietSplit(steady,rate:rate) >= Int(rate*17))
  precondition(InferenceChunks.quietSplit([0.1,0.2],rate:rate) == 2)

  for text in ["","One line","First.\n\n  Second line. \r\n\tThird\n"," \n","a\u{2029}b"] {
   precondition(InferenceChunks.lines(text).map { $0.indent+$0.text+$0.ending }.joined() == text)
  }
  precondition(InferenceChunks.lines("First.\n\n  Second. ").map(\.text) == ["First.","","Second."])
  print("PASS quiet split, progress and exact line structure")
 }
}
