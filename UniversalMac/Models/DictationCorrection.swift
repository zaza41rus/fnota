import Foundation

/// Finds the smallest safe replacement of words fnota has just inserted.
enum DictationCorrection {
 struct Edit:Equatable { let range:NSRange;let text:String }

 private static func plain(_ text:String)->String { text.replacingOccurrences(of:"\u{a0}",with:" ") }

 /// A second pass that lost or invented much of the speech is not an improvement.
 static func plausible(_ better:String,for live:String)->Bool {
  let before = live.split(whereSeparator:\.isWhitespace).count,after = better.split(whereSeparator:\.isWhitespace).count
  return after > 0 && Double(after) >= Double(before)*0.6 && Double(after) <= Double(before)*1.6+3
 }

 /// The field must still hold exactly what was inserted, with the cursor right after it.
 static func edit(value:String,caret:NSRange?,start:Int,inserted:String,better:String)->Edit? {
  let field = value as NSString,length = inserted.utf16.count
  guard start >= 0,length > 0,start+length <= field.length,caret == NSRange(location:start+length,length:0),
        plain(field.substring(with:NSRange(location:start,length:length))) == plain(inserted) else { return nil }
  let old = plain(inserted)
  let new = String(old.prefix(while:\.isWhitespace))+better.trimmingCharacters(in:.whitespacesAndNewlines)
  guard new != old else { return nil }
  // Keep the words before the first difference, so less text changes on screen.
  var kept = old.startIndex
  var index = old.startIndex,other = new.startIndex
  while index < old.endIndex,other < new.endIndex,old[index] == new[other] {
   let space = old[index].isWhitespace
   old.formIndex(after:&index);new.formIndex(after:&other)
   if space { kept = index }
  }
  let offset = old[..<kept].utf16.count
  return Edit(range:NSRange(location:start+offset,length:length-offset),text:(new as NSString).substring(from:offset))
 }
}
