import Foundation
@main struct DictationCorrectionSmoke {
 static func main() {
  func apply(_ value:String,caret:Int?,start:Int,_ inserted:String,_ better:String)->String? {
   guard let edit = DictationCorrection.edit(value:value,caret:caret.map { NSRange(location:$0,length:0) },start:start,inserted:inserted,better:better) else { return nil }
   return (value as NSString).replacingCharacters(in:edit.range,with:edit.text)
  }
  // Text on both sides, emoji and nonbreaking spaces stay untouched.
  precondition(apply("🙂 Итак, привет мир хвост",caret:19,start:8," привет мир","Привет, мир!") == "🙂 Итак, Привет, мир! хвост")
  precondition(apply("a\u{a0}one\u{a0}too tree",caret:14,start:1," one too tree","one two three") == "a\u{a0}one\u{a0}two three")
  let edit = DictationCorrection.edit(value:"one two tree",caret:NSRange(location:12,length:0),start:0,inserted:"one two tree",better:"one two three")
  precondition(edit == .init(range:NSRange(location:8,length:4),text:"three"))
  precondition(apply("one two",caret:7,start:0,"one two","one") == "one")
  precondition(apply("one",caret:3,start:0,"one","one two") == "one two")
  // Nothing to change, a moved cursor, edited text, a selection or an unknown cursor.
  precondition(apply("one two",caret:7,start:0,"one two"," one two ") == nil)
  precondition(apply("one tree",caret:3,start:0,"one tree","one three") == nil)
  precondition(apply("one free",caret:8,start:0,"one tree","one three") == nil)
  precondition(apply("one tree",caret:nil,start:0,"one tree","one three") == nil)
  precondition(apply("one",caret:8,start:0,"one tree","one three") == nil)
  precondition(DictationCorrection.edit(value:"one tree",caret:NSRange(location:4,length:4),start:0,inserted:"one tree",better:"one three") == nil)
  precondition(DictationCorrection.plausible("one two three",for:"one too tree") && DictationCorrection.plausible("yes",for:"yes"))
  precondition(!DictationCorrection.plausible("",for:"one") && !DictationCorrection.plausible("one two",for:"one two three four") && !DictationCorrection.plausible(String(repeating:"a ",count:30),for:"one two three"))
  print("PASS dictation correction keeps surrounding text and refuses changed fields")
 }
}
