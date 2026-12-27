import SwiftUI
import AppKit
struct SpeechSettingsView:View {
 @Bindable var state:AppState
 private var busy:Bool { state.models.downloading || state.recording || state.startingRecording || state.processing }
 var body:some View {
  Form {
   Section {
    ForEach(SpeechModel.catalog) { model in
     HStack(alignment:.top,spacing:12) {
      Image(systemName:state.models.installed(model) ? "cpu" : "shippingbox").font(.title2).frame(width:24).padding(.top,3)
      VStack(alignment:.leading,spacing:4) {
       Text(model.title).font(.headline)
       let live=state.models.dictationMode(model) == .live
       Label(L(live ? "Live dictation" : "Inserts after recording"), systemImage:live ? "waveform" : "text.alignleft").font(.caption.weight(.medium))
       Text(L(model.language)).font(.callout).foregroundStyle(.secondary)
       Text("\(model.size) · CPU · \(model.license)").font(.caption).foregroundStyle(.secondary)
       Text(L(model.purpose)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
       HStack(spacing:12) {
        Link("Learn more…",destination:model.sourceURL)
        if state.models.installed(model) {
         Button("Delete…",role:.destructive) { state.models.remove(model) }.buttonStyle(.plain).foregroundStyle(.red).disabled(busy)
        }
       }.font(.callout)
       if model.architecture == .tinyASR {
        Picker("Insert text",selection:$state.models.tinyASRInsertion) {
         ForEach(TinyASRInsertion.allCases) { Text(L($0.title)).tag($0) }
        }.pickerStyle(.menu).fixedSize().disabled(busy)
        Text(L(state.models.tinyASRInsertion.hint)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
       }
       if state.models.activeID == model.id {
        ProgressView(value:min(1,Double(state.models.received)/Double(max(1,model.bytes))))
        HStack {
         Text(L(state.models.phase))
         if state.models.received > 0 {
          Text(String(format:L("%@ of %@"),ByteCountFormatter.string(fromByteCount:state.models.received,countStyle:.file),model.size)).monospacedDigit()
         }
         Spacer()
         Button("Cancel download") { state.models.task?.cancel() }.controlSize(.small)
        }.font(.callout).foregroundStyle(.secondary)
       } else if let failure=state.models.failures[model.id] {
        Label { Text(L("Download failed")+": "+L(failure)).textSelection(.enabled) } icon: { Image(systemName:"exclamationmark.triangle.fill") }
         .font(.callout).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
       }
      }.frame(maxWidth:.infinity,alignment:.leading)
      Group {
       if state.models.installed(model) {
        if state.models.selectedID==model.id { Label("Active",systemImage:"record.circle.fill").foregroundStyle(Color.accentColor) }
        else { Button("Use model") { state.models.select(model) }.disabled(busy) }
       } else if state.models.activeID == model.id { ProgressView().controlSize(.small) }
       else { Button(state.models.failures[model.id] == nil ? "Download and use" : "Try again") { state.models.install(model) }.disabled(busy) }
      }.controlSize(.small).fixedSize()
     }.padding(.vertical,6)
    }
   } header: {
    VStack(alignment:.leading,spacing:4) {
     Text("Speech recognition").font(.headline)
     Text("Choose a model to enable dictation. Delete models you no longer need to free space.").font(.callout).foregroundStyle(.secondary)
    }
   }
   if !state.models.status.isEmpty { Section { Text(L(state.models.status)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) } }
   Section {
    HStack {
     Button("Verify active model") { state.models.verify() }.disabled(busy || !state.models.installed)
     Spacer()
     Button("Show models in Finder") { try? FileManager.default.createDirectory(at:state.models.root,withIntermediateDirectories:true);NSWorkspace.shared.open(state.models.root) }
    }
   }
  }.formStyle(.grouped)
 }
}
