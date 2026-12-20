import SwiftUI
import AppKit
import ApplicationServices
import Carbon

struct KeyboardLayoutSettingsView: View {
 @Bindable var state: AppState

 var body: some View {
  Form {
   Section {
    Toggle("Automatically switch keyboard layouts", isOn:$state.autoSwitchKeyboardLayout).toggleStyle(.switch)
    ShortcutSettingsRow(state:state,action:.keyboardLayout)
    Text("Corrects a recognized word after Space. Press Esc immediately to undo.")
     .font(.callout).foregroundStyle(.secondary)
    if state.keyboardLayoutNames.count == 2 {
     LabeledContent("Active pair",value:state.keyboardLayoutNames.joined(separator:" ↔ "))
    } else {
     Text("Enable keyboard layouts for exactly two languages in macOS Keyboard settings.")
      .font(.callout).foregroundStyle(.secondary)
    }
    if state.autoSwitchKeyboardLayout && !state.keyboardLayoutSwitcherRunning {
     if state.keyboardLayoutSwitcherPausedForRuSwitcher {
      Text("Automatic switching is paused while RuSwitcher is running.")
       .font(.callout).foregroundStyle(.secondary)
     } else if !accessibility {
      Button("Allow Accessibility…") {
       AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
       open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
      }
     } else {
      Text("If switching is unavailable, allow fnota in Input Monitoring and reopen the app.")
       .font(.callout).foregroundStyle(.secondary)
      Button("Open Input Monitoring") {
       open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
      }
     }
    }
   } header: { Text("Keyboard layout") }
  }
  .formStyle(.grouped)
  .onAppear { state.refreshKeyboardLayoutSwitcher() }
  .onReceive(DistributedNotificationCenter.default().publisher(for:Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String))) { _ in
   Task { @MainActor in state.refreshKeyboardLayoutSwitcher() }
  }
  .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
   state.refreshKeyboardLayoutSwitcher()
  }
 }

 private var accessibility: Bool { AXIsProcessTrusted() }

 private func open(_ url: String) {
  if let url = URL(string: url) { NSWorkspace.shared.open(url) }
 }
}

struct ShortcutSettingsRow:View {
 @Bindable var state:AppState
 let action:ConfigurableShortcut
 var inlineSelection:Binding<ConfigurableShortcut?>? = nil
 @State private var hovering = false
 @State private var recordingShortcut:ConfigurableShortcut?
 @State private var shortcutMonitor:Any?
 @State private var shortcutError:LocalizedStringKey?
 var body:some View {
  let current = state.customShortcuts[action] ?? action.defaultBinding
  let recording = recordingShortcut == action
  Group {
   if inlineSelection != nil {
    VStack(alignment:.trailing,spacing:2) {
     Button {
      if recording { stopShortcutRecording() }
      else { startShortcutRecording(action) }
     } label: {
      shortcutLabel(current,recording:recording)
       .lineLimit(1)
       .padding(.horizontal,4).padding(.vertical,3)
       .foregroundStyle(recording ? Color.accentColor : Color.secondary)
       .background(
        recording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(hovering ? 0.07 : 0),
        in:RoundedRectangle(cornerRadius:4)
       )
       .contentShape(Rectangle())
     }.buttonStyle(.plain)
      .onHover { hovering = $0 }
      .accessibilityLabel(Text("Toggle shortcut"))
      .accessibilityValue(Text(current.label))
     if let shortcutError {
      Text(shortcutError).font(.caption).foregroundStyle(.red).frame(maxWidth:112,alignment:.trailing)
     }
    }
   } else {
    LabeledContent("Toggle shortcut") {
     HStack(spacing:8) {
      Button { startShortcutRecording(action) } label: { shortcutLabel(current,recording:recording) }
      Button("Reset") {
       stopShortcutRecording()
       saveShortcut(action.defaultBinding,for:action)
      }.disabled(current == action.defaultBinding)
     }
    }
    if let shortcutError { Text(shortcutError).font(.callout).foregroundStyle(.red) }
   }
  }
  .onDisappear { stopShortcutRecording() }
  .onChange(of:inlineSelection?.wrappedValue) { _,new in
   if inlineSelection != nil && new != action { stopShortcutRecording() }
  }
  .onReceive(NotificationCenter.default.publisher(for:NSWindow.didResignKeyNotification)) { notification in
   if inlineSelection != nil,(notification.object as? NSWindow)?.identifier?.rawValue == "UniversalMac.StatusPanel" {
    stopShortcutRecording()
   }
  }
  .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) { _ in stopShortcutRecording() }
 }

 private func shortcutLabel(_ current:ShortcutBinding,recording:Bool)->Text {
  recording ? Text("Press shortcut…") : Text(verbatim:current.label)
 }

 private func startShortcutRecording(_ action:ConfigurableShortcut) {
  stopShortcutRecording()
  inlineSelection?.wrappedValue = action
  if inlineSelection != nil {
   NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "UniversalMac.StatusPanel" }?.makeKey()
  }
  shortcutError = nil
  recordingShortcut = action
  shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
   let keyCode = event.keyCode
   let flags = event.modifierFlags
   let repeatKey = event.isARepeat
   let characters = event.charactersIgnoringModifiers
   MainActor.assumeIsolated { () -> Void in
    if keyCode == UInt16(kVK_Escape) && flags.intersection([.command,.option,.control,.shift]).isEmpty {
     stopShortcutRecording()
     return
    }
    guard !repeatKey else { return }
    let modifiers:[(NSEvent.ModifierFlags,UInt32,String)] = [
     (.control,UInt32(controlKey),"⌃"),(.option,UInt32(optionKey),"⌥"),
     (.shift,UInt32(shiftKey),"⇧"),(.command,UInt32(cmdKey),"⌘")
    ]
    let selected = modifiers.filter { flags.contains($0.0) }
    let keys:[UInt16:String] = [
     UInt16(kVK_Space):"Space",UInt16(kVK_LeftArrow):"←",UInt16(kVK_RightArrow):"→",
     UInt16(kVK_UpArrow):"↑",UInt16(kVK_DownArrow):"↓",UInt16(kVK_Return):"↩",
     UInt16(kVK_Tab):"⇥",UInt16(kVK_Escape):"Esc",UInt16(kVK_Delete):"⌫"
    ]
    let character = keys[keyCode] ?? characters?.uppercased()
    guard !flags.intersection([.command,.option,.control]).isEmpty,
          let character,!character.isEmpty,
          character.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 })
    else {
     shortcutError = "Use Control, Option, or Command with another key."
     return
    }
    let binding = ShortcutBinding(keyCode:UInt32(keyCode),modifiers:selected.reduce(0) { $0 | $1.1 },
                                  label:selected.map { $0.2 }.joined()+character)
    stopShortcutRecording()
    saveShortcut(binding,for:action)
   }
   return nil
  }
 }
 private func stopShortcutRecording() {
  if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
  shortcutMonitor = nil
  recordingShortcut = nil
  if inlineSelection?.wrappedValue == action { inlineSelection?.wrappedValue = nil }
 }
 private func saveShortcut(_ binding:ShortcutBinding,for action:ConfigurableShortcut) {
  shortcutError = state.setShortcut(binding,for:action) ? nil : "This shortcut is already in use."
 }
}
