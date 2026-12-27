import Foundation

/// Where long input may be divided before local inference.
enum InferenceChunks {
 /// The quietest moment near the end of a chunk, so a cut falls between words.
 static func quietSplit(_ samples:[Float],rate:Double,searching seconds:Double = 8)->Int {
  let window = max(1,Int(rate*0.2)),hop = max(1,Int(rate*0.02))
  let first = max(samples.count/2,samples.count-Int(rate*seconds))
  guard first+window <= samples.count else { return samples.count }
  var best = samples.count,lowest = Float.infinity
  for start in stride(from:first,through:samples.count-window,by:hop) {
   var power:Float = 0
   for index in stride(from:start,to:start+window,by:4) { power += samples[index]*samples[index] }
   if power <= lowest { lowest = power;best = start+window/2 }
  }
  return best
 }

 struct Line:Equatable { let indent:String;let text:String;let ending:String }
 /// Translation models drop line breaks and indentation. Keep them outside the translated text.
 static func lines(_ text:String)->[Line] {
  var result:[Line] = [],start = text.startIndex
  while start < text.endIndex {
   let end = text[start...].firstIndex(where:\.isNewline) ?? text.endIndex
   let next = end < text.endIndex ? text.index(after:end) : end
   let line = text[start..<end]
   let from = line.firstIndex { !$0.isWhitespace } ?? line.endIndex
   let to = line.lastIndex { !$0.isWhitespace }.map(line.index(after:)) ?? from
   result.append(Line(indent:String(line[..<from]),text:String(line[from..<to]),ending:String(line[to...])+String(text[end..<next])))
   start = next
  }
  return result
 }
}
