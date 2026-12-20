import Foundation
import Carbon
struct ShortcutBinding:Codable,Equatable,Sendable {
 var keyCode:UInt32
 var modifiers:UInt32
 var label:String
 var isFn:Bool { keyCode == 63 && modifiers == 0 }
 static let voice = ShortcutBinding(keyCode:63,modifiers:0,label:"Fn")
 static let translate = ShortcutBinding(keyCode:63,modifiers:0,label:"Fn ×2")
 static let keepAwake = ShortcutBinding(keyCode:UInt32(kVK_ANSI_K),modifiers:UInt32(controlKey | optionKey | cmdKey),label:"⌃⌥⌘K")
 static func load(_ key:String,default value:Self)->Self {
  guard let data = UserDefaults.standard.data(forKey:key),let binding = try? JSONDecoder().decode(Self.self,from:data) else { return value }; return binding
 }
 func save(_ key:String) { if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data,forKey:key) } }
}

enum ConfigurableShortcut:UInt32,CaseIterable {
 case awake = 3
 case keyboardLayout = 4

 var preferenceKey:String {
  switch self {
  case .awake: "keepAwakeShortcut"
  case .keyboardLayout: "keyboardLayoutShortcut"
  }
 }

 var defaultBinding:ShortcutBinding {
  switch self {
  case .awake: .keepAwake
  case .keyboardLayout:
   ShortcutBinding(keyCode:UInt32(kVK_ANSI_L),modifiers:UInt32(controlKey | optionKey | cmdKey),label:"⌃⌥⌘L")
  }
 }
}
