import SwiftUI
import AppKit
@MainActor final class AppDelegate:NSObject,NSApplicationDelegate {
 var state:AppState?
 func applicationDidFinishLaunching(_ notification:Notification) { NSApp.setActivationPolicy(.accessory); state?.startServices()
  if CommandLine.arguments.contains("--setup-closed-lid"),let state {
   NSApp.activate(ignoringOtherApps:true)
   state.sleep.closedLid.setEnabled(true,awake:state.sleep.enabled)
  }
 }
 func applicationWillTerminate(_ notification:Notification) { state?.overlay.hideRecording(); state?.audio.restoreOutput(); state?.sleep.stop(preservePreference:true); state?.shortcuts.unregister(); state?.keyboardLayoutSwitcher.stop() }
}
@main struct UniversalMacApp:App {
 @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
 private let state:AppState
 init() { let value=AppState();state=value;delegate.state=value }
 var body:some Scene {
  MenuBarExtra {
   AppMenu(state:state).environment(\.locale,Locale(identifier:state.uiLanguage))
  } label: { StatusIconView(state:state) }.menuBarExtraStyle(.window)
  Settings { ContentView(state:state).environment(\.locale,Locale(identifier:state.uiLanguage)) }.defaultSize(width:900,height:650).windowResizability(.contentMinSize).windowToolbarStyle(.unified)
 }
}


private struct StatusIconView:View {
 let state:AppState
 @Environment(\.openSettings) private var openSettings
 var body:some View {
  statusImage
   .accessibilityLabel(state.sleep.active ? Text("Keep macOS awake") : Text("fnota"))
   .onAppear {
   if let index=CommandLine.arguments.firstIndex(of:"--show-settings") {
    if CommandLine.arguments.count>index+1 { state.settingsPage=CommandLine.arguments[index+1] }
    NSApp.activate(ignoringOtherApps:true);openSettings()
   }
  }
 }

 private var statusImage:Image {
  guard let original = NSImage(systemSymbolName:"fn",accessibilityDescription:nil) else {
   return Image(systemName:"fn")
  }
  let sizing = NSImage.SymbolConfiguration(pointSize:15,weight:.regular)
  if state.sleep.active,
     let tinted = original.withSymbolConfiguration(sizing.applying(.init(paletteColors:[.controlAccentColor]))) {
   return Image(nsImage:tinted).renderingMode(.original)
  }
  let symbol = original.withSymbolConfiguration(sizing) ?? original
  return Image(nsImage:symbol).renderingMode(.template)
 }

}
