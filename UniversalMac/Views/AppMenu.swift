import SwiftUI
import AppKit

struct AppMenu:View {
 @Bindable var state:AppState
 @Environment(\.openSettings) private var openSettings
 @State private var choosingAwakeOptions = false
 @State private var minutes = 30
 @State private var panelHeight:CGFloat = 240
 private let panelWidth:CGFloat = 340

 var body:some View {
  VStack(spacing:0) {
   awakeRow
   HStack {
    Text("Automatically switch keyboard layouts")
    Spacer()
    Toggle("Automatically switch keyboard layouts",isOn:$state.autoSwitchKeyboardLayout)
     .labelsHidden().toggleStyle(.switch).fixedSize()
   }
   .frame(minHeight:42)
   .help("Corrects a recognized word after Space. Press Esc immediately to undo.")
   Divider().padding(.vertical,4)
   feature(voice:true)
   feature(voice:false)
   Divider().padding(.vertical,4)
   menuAction("Settings…",hint:"⌘,") { showWindow(permissionsMissing ? "permissions" : "speech") }
    .keyboardShortcut(",",modifiers:.command)
   menuAction("Quit",hint:"⌘Q") { NSApp.terminate(nil) }
    .keyboardShortcut("q",modifiers:.command)
  }
  .padding(.horizontal,16).padding(.vertical,8).frame(width:panelWidth)
  .font(.system(size:14)).controlSize(.regular)
  .fixedSize(horizontal:false,vertical:true)
  .onGeometryChange(for:CGFloat.self,of: { $0.size.height }) { panelHeight = $0 }
  .background(StatusPanelMarker(preferredHeight:panelHeight,preferredWidth:panelWidth).frame(width:0,height:0))
  .onAppear { state.translationModels.refreshInstalled();state.refreshSystemState() }
 }

 private var awakeRow:some View {
  HStack(spacing:8) {
   Text("Keep macOS awake")
   Spacer(minLength:0)
   if state.sleep.enabled {
    Button {
     minutes = state.sleep.durationStep >= 121 ? 30 : max(1,Int(state.sleep.durationStep))
     state.sleep.refreshRunningApplications()
     choosingAwakeOptions = true
    } label: {
     HStack(spacing:4) {
      if !state.sleep.applicationID.isEmpty {
       Image(systemName:"macwindow").accessibilityHidden(true)
      }
      Text(state.sleep.durationStep >= 121 ? L("Until turned off") : state.sleep.countdownLabel)
       .monospacedDigit()
      Image(systemName:"chevron.down").font(.caption2).accessibilityHidden(true)
     }.font(.caption).lineLimit(1)
    }
    .accessibilityLabel(Text("Awake options"))
    .popover(isPresented:$choosingAwakeOptions) { awakeOptions }
   }
   Toggle("Keep macOS awake",isOn:Binding(get:{state.sleep.enabled},set:setAwake))
    .labelsHidden().toggleStyle(.switch).fixedSize()
  }
  .frame(minHeight:42)
  .disabled(!state.sleep.closedLid.installed)
 }

 private var awakeOptions:some View {
  VStack(alignment:.leading,spacing:12) {
   Picker("Application",selection:Binding(get:{state.sleep.applicationID},set:{ id in
    if id.isEmpty { state.sleep.clearApplication() }
    else if let application = state.sleep.runningApplications.first(where:{ $0.id == id }) {
     state.sleep.selectApplication(application)
    }
   })) {
    Text("Any").tag("")
    if !state.sleep.applicationID.isEmpty,
       !state.sleep.runningApplications.contains(where:{ $0.id == state.sleep.applicationID }) {
     Text(state.sleep.applicationName).tag(state.sleep.applicationID)
    }
    ForEach(state.sleep.runningApplications) { application in
     Text(application.name).tag(application.id)
    }
   }.pickerStyle(.menu)
   Stepper(value:$minutes,in:1...120) {
    HStack {
     Text("Minutes")
     TextField("Minutes",value:$minutes,format:.number).frame(width:52)
    }
   }
   HStack {
    Button("Unlimited") { state.sleep.setDuration(121);choosingAwakeOptions = false }
    Spacer()
    Button("Start timer") { state.sleep.setDuration(Double(min(120,max(1,minutes))));choosingAwakeOptions = false }
     .buttonStyle(.borderedProminent)
   }
  }.padding(14).frame(width:275)
 }

 private func setAwake(_ enabled:Bool) {
  if enabled { state.sleep.clearApplication();state.sleep.setDuration(121) }
  else { state.sleep.stop() }
 }

 private var permissionsMissing:Bool {
  state.permissions.issues.contains { $0.id == "microphone" || $0.id == "accessibility" }
   || !state.sleep.closedLid.installed
 }

 private func showWindow(_ page:String) {
  state.settingsPage = page
  _ = SelectionBridge.dismissStatusPanels(NSApp.windows,keyWindow:NSApp.keyWindow)
  NSApp.activate(ignoringOtherApps:true)
  openSettings()
 }

 private func menuAction(_ title:LocalizedStringKey,hint:String,action:@escaping () -> Void) -> some View {
  Button(action:action) {
   HStack {
    Text(title)
    Spacer()
    Text(hint).foregroundStyle(.secondary).accessibilityHidden(true)
   }.frame(maxWidth:.infinity,minHeight:30,alignment:.leading).contentShape(Rectangle())
  }.buttonStyle(MenuRowButtonStyle())
 }

 private func feature(voice:Bool) -> some View {
  let hasModel = voice ? state.voiceEnabled : state.translationEnabled
  let relevantIssue = state.permissions.issues.first { issue in
   if issue.id == "accessibility" { return true }
   if voice { return issue.id == "microphone" }
   return issue.id == NSWorkspace.shared.frontmostApplication?.bundleIdentifier
  }
  return HStack {
   Text(voice ? "Dictation" : "Browser translation")
   Spacer()
   if let relevantIssue {
    Button(relevantIssue.id == "microphone" ? "Allow microphone" : "Permissions") { showWindow("permissions") }
     .controlSize(.small)
   } else if !hasModel {
    Button("Models") { showWindow(voice ? "speech" : "translation") }
     .controlSize(.small)
   } else {
    Text(voice ? "Hold Fn" : "Fn × 2").foregroundStyle(.secondary)
   }
  }.frame(minHeight:34)
 }
}
