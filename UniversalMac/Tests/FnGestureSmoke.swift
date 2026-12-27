import Foundation
@main struct FnGestureSmoke {
 static func main() {
  var g=FnGesture()
  g.press(at:0);precondition(g.release(at:0.08).isEmpty,"single tap must not record")
  g.press(at:0.20);precondition(g.release(at:0.28)==[.translate],"double tap translates only")
  g.press(at:1);precondition(g.advance(at:1.1).isEmpty)
  precondition(g.advance(at:1.23)==[.voiceDown]);precondition(g.advance(at:1.5).isEmpty)
  precondition(g.release(at:2)==[.voiceUp],"release stops dictation")
  g.press(at:3);_ = g.release(at:3.05);g.press(at:4)
  precondition(g.release(at:4.08).isEmpty,"slow taps must not translate")
  g.press(at:4.2);precondition(g.advance(at:4.43)==[.voiceDown],"held second press is voice")
  precondition(g.release(at:5)==[.voiceUp])
  g.press(at:6);precondition(g.advance(at:6.23)==[.voiceDown]);precondition(g.reset()==[.voiceUp]);precondition(g.release(at:6.3).isEmpty)
  g.press(at:7);precondition(g.release(at:7.3)==[.voiceDown,.voiceUp],"delayed timer must not misclassify hold")
  g.press(at:8);_ = g.release(at:8.05);_ = g.reset();g.press(at:8.1);precondition(g.release(at:8.15).isEmpty,"reset clears pending double tap")
  g.press(at:9);precondition(g.interrupt(at:9.1).isEmpty);precondition(g.advance(at:9.3).isEmpty,"Fn+key must not start dictation")
  precondition(g.release(at:9.5).isEmpty)
  g.press(at:9.6);precondition(g.release(at:9.65).isEmpty,"Fn+key must not count as a first tap")
  g.press(at:11);_ = g.advance(at:11.23);precondition(g.interrupt(at:11.5)==[.voiceCancel],"a slow combination discards dictation")
  precondition(g.release(at:12).isEmpty)
  g.press(at:13);_ = g.advance(at:13.23);precondition(g.interrupt(at:14.5).isEmpty,"a late key keeps dictation")
  precondition(g.release(at:15)==[.voiceUp])
  g.press(at:16);precondition(g.interrupt(at:15.9).isEmpty);precondition(g.advance(at:16.23)==[.voiceDown],"an earlier key must not cancel");_ = g.release(at:17)
  g.press(at:18);_ = g.release(at:18.05);precondition(g.interrupt(at:18.02).isEmpty)
  g.press(at:18.2);precondition(g.release(at:18.25).isEmpty,"a key seen after release prevents translation")
  print("PASS: single tap, double tap, hold, repeat, slow taps, held second press, cancellation, delayed timer and Fn combinations")
 }
}
