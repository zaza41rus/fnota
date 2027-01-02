import Foundation

/// What the recognizer adds after each piece of sound.
struct CaptionUpdate:Codable,Sendable,Equatable {
 /// Words that will not change.
 var words:[String]
 /// The rest of the current phrase, still changing.
 var open:String
 var language:String
}

/// Collects settled words into sentences.
struct CaptionText {
 private(set) var sentences:[String] = []
 private(set) var current:[String] = []
 private(set) var open = ""
 private(set) var language = ""
 private var changedAt = 0.0
 /// Everything heard recently, with the changing end.
 var text:String { (sentences+[current.joined(separator:" "),open]).filter { !$0.isEmpty }.joined(separator:" ") }

 private static func ends(_ word:String)->Bool {
  word.last { !"\"'”»)]".contains($0) }.map { ".?!…。？！".contains($0) } ?? false
 }
 private mutating func close()->[String] {
  guard !current.isEmpty else { return [] }
  let sentence = current.joined(separator:" ")
  current = []
  sentences.append(sentence)
  // Old text has left the screen long ago.
  if sentences.count > 12 { sentences.removeFirst(6) }
  return [sentence]
 }
 /// Returns the sentences completed by this update. `now` is in seconds.
 mutating func add(_ update:CaptionUpdate,now:Double)->[String] {
  var done:[String] = []
  if update.language != language {
   done += close()
   language = update.language
  }
  for word in update.words {
   current.append(word)
   // Without punctuation, a long phrase is still shown in parts.
   if Self.ends(word) || current.count >= 30 || (current.count >= 12 && word.hasSuffix(",")) { done += close() }
  }
  if !update.words.isEmpty || update.open != open { changedAt = now }
  else if open.isEmpty,now-changedAt > 1.5 { done += close() }
  open = update.open
  return done
 }
}

enum CaptionLines {
 /// The last lines of the paragraphs. Lines break from the start of each paragraph,
 /// so words already on screen stay in place while new ones are added.
 static func last(_ count:Int,of paragraphs:[String],width:Double,measure:(String)->Double)->[String] {
  var result:[String] = []
  for paragraph in paragraphs.reversed() {
   var lines:[String] = [],line = ""
   for word in paragraph.split(whereSeparator:\.isWhitespace) {
    let longer = line.isEmpty ? String(word) : line+" "+word
    if line.isEmpty || measure(longer) <= width { line = longer }
    else { lines.append(line);line = String(word) }
   }
   if !line.isEmpty { lines.append(line) }
   result = lines+result
   if result.count >= count { break }
  }
  return Array(result.suffix(count))
 }
}
