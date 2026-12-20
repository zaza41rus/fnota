import SwiftUI
import AppKit

struct AppMenu:View {
 @Bindable var state:AppState
 let codexLimits:CodexLimitsMonitor
 @Environment(\.openSettings) private var openSettings
 @State private var choosingAwakeOptions = false
 @AppStorage("menuShowsFeatureDetails") private var showingDetails = true
 @State private var editingShortcut:ConfigurableShortcut?
 @State private var panelHeight:CGFloat = 175
 private var panelWidth:CGFloat { codexLimits.isRunning ? 396 : 260 }

 var body:some View {
  VStack(spacing:0) {
   awakeRow
   if showingDetails {
    if codexLimits.isRunning { CodexLimitsView(monitor:codexLimits) }
    else { featureDetails }
   }
   detailsDivider
   menuAction("Settings…",hint:"⌘,") { showWindow(permissionsMissing ? "permissions" : "speech") }
    .keyboardShortcut(",",modifiers:.command)
   menuAction("Quit",hint:"⌘Q") { NSApp.terminate(nil) }
    .keyboardShortcut("q",modifiers:.command)
  }
  .padding(.horizontal,12).padding(.top,10).padding(.bottom,6).frame(width:panelWidth)
  .font(.system(size:NSFont.systemFontSize,weight:.regular)).controlSize(.regular)
  .fixedSize(horizontal:false,vertical:true)
  .onGeometryChange(for:CGFloat.self,of: { $0.size.height }) { panelHeight = $0 }
  .background(StatusPanelMarker(preferredHeight:panelHeight,preferredWidth:panelWidth).frame(width:0,height:0))
  .onChange(of:codexLimits.isRunning) { editingShortcut = nil }
  .onAppear { state.translationModels.refreshInstalled();state.refreshSystemState() }
 }

 private var awakeRow:some View {
  VStack(alignment:.leading,spacing:0) {
   HStack(alignment:.center,spacing:8) {
    Text("Keep awake")
    Spacer(minLength:0)
    ShortcutSettingsRow(state:state,action:.awake,inlineSelection:$editingShortcut)
     .font(.system(size:NSFont.smallSystemFontSize))
    Toggle("Keep awake",isOn:Binding(get:{state.sleep.enabled},set:state.setAwake))
     .labelsHidden().toggleStyle(.switch).fixedSize()
   }.frame(minHeight:32)
   if state.sleep.enabled {
    Button {
     choosingAwakeOptions = true
    } label: {
     HStack(spacing:4) {
      if !state.sleep.applicationID.isEmpty {
       Image(systemName:"macwindow").accessibilityHidden(true)
      }
      Text(state.sleep.durationStep >= 121 ? L("Until turned off") : state.sleep.countdownLabel)
       .monospacedDigit()
      Image(systemName:"chevron.up.chevron.down").font(.system(size:9)).accessibilityHidden(true)
     }.font(.system(size:NSFont.smallSystemFontSize)).foregroundStyle(.secondary).lineLimit(1)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Awake options"))
    .accessibilityValue(Text(state.sleep.durationStep >= 121 ? L("Until turned off") : state.sleep.countdownLabel))
    .popover(isPresented:$choosingAwakeOptions) {
     VStack(alignment:.leading,spacing:12) {
      AwakeControls(state:state) { choosingAwakeOptions = false }
     }.padding(14).frame(width:275)
    }
   }
  }
 }

 private var detailsDivider:some View {
  let lineColor = Color(nsColor:.separatorColor)
  return Button {
   editingShortcut = nil
   showingDetails.toggle()
  } label: {
   HStack(spacing:8) {
    Rectangle().fill(lineColor).frame(height:1)
    Path { path in
     path.move(to:CGPoint(x:0.5,y:1))
     path.addLine(to:CGPoint(x:6,y:6))
     path.addLine(to:CGPoint(x:11.5,y:1))
    }
     .stroke(Color(nsColor:.tertiaryLabelColor),style:StrokeStyle(lineWidth:1,lineCap:.round,lineJoin:.round),antialiased:false)
     .frame(width:12,height:7)
     .rotationEffect(.degrees(showingDetails ? 180 : 0))
     .accessibilityHidden(true)
    Rectangle().fill(lineColor).frame(height:1)
   }.frame(minHeight:30).contentShape(Rectangle())
  }
  .buttonStyle(.plain)
  .accessibilityLabel(Text(detailsToggleLabel))
 }

 private var detailsToggleLabel:LocalizedStringKey {
  if codexLimits.isRunning {
   return showingDetails ? "Hide Codex limits" : "Show Codex limits"
  }
  return showingDetails ? "Hide feature details" : "Show feature details"
 }

 private var featureDetails:some View {
  VStack(alignment:.leading,spacing:0) {
   featureHint("Dictation",hint:Text("Hold Fn"))
   featureHint("Translate page",hint:Text(verbatim:"Fn × 2"))
   HStack {
    Text("Auto-switch layout").foregroundStyle(.secondary)
    Spacer()
    ShortcutSettingsRow(state:state,action:.keyboardLayout,inlineSelection:$editingShortcut)
   }.frame(minHeight:28)
  }
  .padding(.top,12).padding(.bottom,8)
 }

 private func featureHint(_ title:LocalizedStringKey,hint:Text)->some View {
  HStack {
   Text(title)
   Spacer()
   hint.lineLimit(1)
  }.frame(minHeight:28).foregroundStyle(.secondary)
 }

 private var permissionsMissing:Bool {
  state.permissions.issues.contains { $0.id == "microphone" || $0.id == "accessibility" }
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
    Text(hint).font(.system(size:NSFont.smallSystemFontSize)).foregroundStyle(.secondary).accessibilityHidden(true)
   }.frame(maxWidth:.infinity,minHeight:24,alignment:.leading).contentShape(Rectangle())
  }.buttonStyle(MenuRowButtonStyle())
 }

}

private struct AwakeControls:View {
 @Bindable var state:AppState
 var onApply:() -> Void = {}
 @State private var minutes = 30
 var body:some View {
  Group {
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
    Button("Unlimited") { state.sleep.setDuration(121);onApply() }
    Spacer()
    Button("Start timer") { state.sleep.setDuration(Double(min(120,max(1,minutes))));onApply() }
     .buttonStyle(.borderedProminent)
   }
  }.onAppear {
   state.sleep.refreshRunningApplications()
   minutes = state.sleep.durationStep >= 121 ? 30 : max(1,Int(state.sleep.durationStep))
  }
 }

}

struct KeepAwakeSettingsView:View {
 @Bindable var state:AppState
 var body:some View {
  Form {
   Section {
    Toggle("Keep awake",isOn:Binding(get:{state.sleep.enabled},set:state.setAwake))
     .toggleStyle(.switch)
    if state.sleep.enabled { AwakeControls(state:state) }
    ShortcutSettingsRow(state:state,action:.awake)
   } header: { Text("Keep awake") }
   Section {
    HStack(alignment:.top,spacing:12) {
     Image(systemName:state.sleep.closedLid.installed ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(state.sleep.closedLid.installed ? .green : .orange)
     VStack(alignment:.leading,spacing:4) {
      Text("Keep macOS awake")
      Text("The system helper enables working with the lid closed. Administrator approval is needed once.").font(.callout).foregroundStyle(.secondary)
     }.frame(maxWidth:.infinity,alignment:.leading)
     if state.sleep.closedLid.installed { Text("Installed").foregroundStyle(.secondary) }
     else { Button("Install helper") { state.sleep.closedLid.setEnabled(true,awake:state.sleep.enabled) }.disabled(state.sleep.closedLid.installing) }
    }
    if state.sleep.closedLid.installed { Button("Remove closed-lid helper…",role:.destructive) { state.sleep.stop();state.sleep.closedLid.uninstall() }.disabled(state.sleep.closedLid.installing) }
    if !state.sleep.closedLid.message.isEmpty { Text(state.sleep.closedLid.message).font(.callout).foregroundStyle(.secondary) }
   } header: { Text("System helper") }
  }.formStyle(.grouped)
 }
}
