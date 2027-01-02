import Foundation
@main struct CaptionTextSmoke {
 static func main() {
  var text = CaptionText()
  func add(_ words:String,open:String = "",_ language:String = "en",at now:Double)->[String] {
   text.add(.init(words:words.split(separator:" ").map(String.init),open:open,language:language),now:now)
  }
  precondition(add("Hello",open:"every one",at:0) == [] && text.text == "Hello every one")
  precondition(add("everyone. How are",open:"you",at:0.3) == ["Hello everyone."] && text.text == "Hello everyone. How are you")
  precondition(add("you? “Fine.” And",at:0.6) == ["How are you?","“Fine.”"])
  // A pause ends a phrase without punctuation, but only once.
  precondition(add("",at:1) == [] && add("",at:2.5) == ["And"] && add("",at:9) == [])
  // Another language starts a new sentence.
  precondition(add("unfinished",at:10) == [] && add("Привет",open:"мир","ru",at:10.3) == ["unfinished"] && text.language == "ru")
  precondition(add(String(repeating:"слово ",count:31),"ru",at:11).count == 1)
  for index in 0..<100 { _ = add("Sentence \(index).","ru",at:12) }
  precondition(text.sentences.count <= 12 && text.sentences.last == "Sentence 99.")
  // Lines already shown do not move while words are added.
  func lines(_ count:Int,_ paragraphs:[String])->[String] { CaptionLines.last(count,of:paragraphs,width:11) { Double($0.count) } }
  precondition(lines(2,["one two three four five"]) == ["three four","five"] && lines(2,["one two three four five six"]) == ["three four","five six"])
  precondition(lines(3,["old","first line here","second"]) == ["first line","here","second"] && lines(2,["extraordinarily long"]) == ["extraordinarily","long"] && lines(2,[""]) == [])
  print("PASS caption sentences, pauses, languages and bounded history")
 }
}
