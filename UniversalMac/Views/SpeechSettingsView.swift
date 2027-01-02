import SwiftUI
import AppKit
struct SpeechSettingsView:View {
 @Bindable var state:AppState
 private var busy:Bool { state.models.downloading || state.recording || state.startingRecording || state.processing }
 private func modeLabel(_ model:SpeechModel)->some View {
  let live = state.models.dictationMode(model) == .live
  return Label(L(live ? "Live dictation" : "Inserts after recording"),systemImage:live ? "waveform" : "text.alignleft")
 }
 var body:some View {
  Form {
   Section {
    ForEach(SpeechModel.catalog) { model in
     HStack(alignment:.top,spacing:12) {
      Image(systemName:state.models.installed(model) ? "cpu" : "shippingbox").font(.title2).frame(width:24).padding(.top,3)
      VStack(alignment:.leading,spacing:4) {
       Text(model.title).font(.headline)
       modeLabel(model).font(.caption.weight(.medium))
       Text(L(model.language)).font(.callout).foregroundStyle(.secondary)
       Text(model.isApple ? L("Stored and updated by macOS") : "\(model.size) · CPU · \(model.license)").font(.caption).foregroundStyle(.secondary)
       Text(L(model.purpose)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
       HStack(spacing:12) {
        Link("Learn more…",destination:model.sourceURL)
        if state.models.installed(model),!model.isApple {
         Button("Delete…",role:.destructive) { state.models.remove(model) }.buttonStyle(.plain).foregroundStyle(.red).disabled(busy)
        }
       }.font(.callout)
       if model.architecture == .tinyASR { TinyASRInsertionPicker(models:state.models).disabled(busy) }
       if model.isApple { AppleLanguagePicker(models:state.models).disabled(busy) }
       if state.models.outdated(model),state.models.activeID != model.id {
        HStack(spacing:8) {
         Text("A more accurate English model is available.").foregroundStyle(.secondary)
         Button("Update") { state.models.install(model) }.controlSize(.small).disabled(busy)
        }.font(.callout)
       }
       SpeechDownloadStatus(models:state.models,model:model)
      }.frame(maxWidth:.infinity,alignment:.leading)
      Group {
       if state.models.installed(model) {
        if state.models.selectedID==model.id { Label("Active",systemImage:"record.circle.fill").foregroundStyle(Color.accentColor) }
        else { Button("Use model") { state.models.select(model) }.disabled(busy) }
       } else if state.models.activeID == model.id { ProgressView().controlSize(.small) }
       else { Button(L(state.models.failures[model.id] == nil ? "Download and use" : "Try again")) { state.models.install(model) }.disabled(busy) }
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
     Button("Verify active model") { state.models.verify() }.disabled(busy || !state.models.installed || state.models.selected.isApple)
     Spacer()
     Button("Show models in Finder") { try? FileManager.default.createDirectory(at:state.models.root,withIntermediateDirectories:true);NSWorkspace.shared.open(state.models.root) }
    }
   }
  }.formStyle(.grouped)
 }
}

private struct TinyASRInsertionPicker:View {
 @Bindable var models:ModelStore
 var body:some View {
  Picker("Insert text",selection:$models.tinyASRInsertion) {
   ForEach(TinyASRInsertion.allCases) { option in Text(L(option.title)).tag(option) }
  }.pickerStyle(.menu).fixedSize()
  Text(L(models.tinyASRInsertion.hint)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
 }
}

private struct AppleLanguagePicker:View {
 @Bindable var models:ModelStore
 private func name(_ locale:String)->String { Locale.current.localizedString(forIdentifier:locale) ?? locale }
 var body:some View {
  let locales = Set(models.appleLocales+[models.appleLocale]).sorted { name($0) < name($1) }
  Picker("Dictation language",selection:$models.appleLocale) {
   ForEach(locales,id:\.self) { locale in Text(name(locale)).tag(locale) }
  }.pickerStyle(.menu).fixedSize()
 }
}

/// Progress, or the reason of a failure, next to the model it belongs to.
private struct SpeechDownloadStatus:View {
 let models:ModelStore
 let model:SpeechModel
 private var fraction:Double { min(1,Double(models.received)/Double(model.isApple ? 100 : max(1,model.bytes))) }
 private var amount:String {
  model.isApple ? "\(models.received)%" : String(format:L("%@ of %@"),ByteCountFormatter.string(fromByteCount:models.received,countStyle:.file),model.size)
 }
 var body:some View {
  if models.activeID == model.id {
   ProgressView(value:fraction)
   HStack {
    Text(L(models.phase))
    if models.received > 0 { Text(amount).monospacedDigit() }
    Spacer()
    Button("Cancel download") { models.task?.cancel() }.controlSize(.small)
   }.font(.callout).foregroundStyle(.secondary)
  } else if let failure = models.failures[model.id] {
   let message = L("Download failed")+": "+L(failure)
   Label(message,systemImage:"exclamationmark.triangle.fill")
    .font(.callout).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
  }
 }
}
