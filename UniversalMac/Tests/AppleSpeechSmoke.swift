import Foundation
@main struct AppleSpeechSmoke {
 static func main() async throws {
  var words = SettledWords()
  words.add("Сегодня",start:0,end:1,final:false)
  words.add("Сегодня хорошая пого",start:0,end:2,final:false)
  precondition(words.words == ["Сегодня"],"\(words.words)")
  words.add("Сегодня хорошая погода мы",start:0,end:3,final:false)
  precondition(words.words == ["Сегодня","хорошая"],"\(words.words)")
  // The next phrase must not get ahead of the current one.
  words.add("Потом домой и спать",start:3,end:4,final:false)
  words.add("Сегодня хорошая погода, мы гуляем.",start:0,end:3,final:true)
  precondition(words.words.joined(separator:" ") == "Сегодня хорошая погода, мы гуляем.","\(words.words)")
  // Two inserted words became one: nothing is lost or repeated.
  words.add("что бы ни случилось с нами",start:3,end:5,final:false)
  words.add("что бы ни случилось с нами",start:3,end:5,final:false)
  words.add("чтобы ни случилось с нами .",start:3,end:5,final:true)
  precondition(words.words.suffix(6) == ["что","бы","ни","случилось","с","нами"],"\(words.words)")
  for (preferred,expected) in [(["en-US","ru-US"],"ru_RU"),(["en-GB"],"en_GB"),(["en-DE"],"en_US"),(["uk-UA","de-AT"],"de_DE"),(["zh-Hans-CN"],"zh_CN"),(["fi-FI"],"en_US")] {
   precondition(AppleSpeech.defaultLocale(preferred) == expected,"\(preferred) → \(AppleSpeech.defaultLocale(preferred))")
  }
  let locales = await AppleSpeech.locales()
  precondition(locales.contains("ru_RU") && locales.contains("en_US"),"\(locales)")
  // Without the language macOS must report an error instead of hanging.
  if await !AppleSpeech.installed("ru_RU") {
   let live = AppleLiveSession { _ in }
   do { for try await _ in live.prepare(locale:"ru_RU") {};print("session started without assets") }
   catch { print("missing language:",error.localizedDescription) }
   _ = await live.finish()
  }
  print("PASS Apple settled words, languages and missing language")
 }
}
