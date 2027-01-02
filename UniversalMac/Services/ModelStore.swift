import AppKit
import CryptoKit

/// Async downloads do not call back with progress, but their task counts the bytes.
private final class DownloadMonitor:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
 private let lock=NSLock()
 private var task:URLSessionTask?
 var received:Int64 { lock.withLock { task?.countOfBytesReceived ?? 0 } }
 func urlSession(_ session:URLSession,didCreateTask task:URLSessionTask) { lock.withLock { self.task=task } }
}

@MainActor @Observable final class ModelStore {
 let root:URL
 var selectedID:String { didSet { preferences.set(selectedID,forKey:"speechModelID") } }
 private let preferences:UserDefaults
 var revision=0
 var status=""
 var downloading=false
 /// The model being downloaded, its received bytes and current step.
 private(set) var activeID:String?
 private(set) var received:Int64=0
 private(set) var phase=""
 /// Why the last download of a model failed.
 private(set) var failures:[String:String]=[:]
 var tinyASRInsertion:TinyASRInsertion { didSet { preferences.set(tinyASRInsertion.rawValue,forKey:"tinyASRInsertion") } }
 func dictationMode(_ model:SpeechModel)->SpeechModel.DictationMode {
  model.architecture == .tinyASR ? (tinyASRInsertion == .afterRecording ? .afterRecording : .live) : model.dictationMode
 }
 /// Language of Apple recognition, and whether macOS already has its model.
 var appleLocale:String { didSet { preferences.set(appleLocale,forKey:"appleSpeechLocale");appleReady=false;failures[SpeechModel.apple.id]=nil;refreshApple() } }
 private(set) var appleReady:Bool { didSet { preferences.set(appleReady,forKey:"appleSpeechReady") } }
 private(set) var appleLocales:[String]=[]
 private func refreshApple() {
  Task {
   if appleLocales.isEmpty { appleLocales=await AppleSpeech.locales() }
   let locale=appleLocale,ready=await AppleSpeech.installed(locale)
   if locale==appleLocale,ready != appleReady { appleReady=ready }
  }
 }
 private func installApple() {
  let id=SpeechModel.apple.id,locale=appleLocale
  downloading=true;activeID=id;received=0;failures[id]=nil;status="";phase="Connecting…"
  task=Task {
   defer { downloading=false;activeID=nil;revision += 1 }
   do {
    try await AppleSpeech.install(locale) { fraction in
     if self.activeID==id,fraction > 0 { self.received=Int64(fraction*100);self.phase="Downloading…" }
    }
    try Task.checkCancellation()
    guard await AppleSpeech.installed(locale) else { throw AppFailure.message("macOS did not install this language") }
    appleReady=true;selectedID=id;status="Model installed, verified and selected"
   } catch {
    if error is CancellationError || Task.isCancelled { status="Download cancelled" }
    else { failures[id]=error.localizedDescription+" "+L("Turn on Dictation for this language in System Settings → Keyboard, then try again.") }
   }
  }
 }
 var task:Task<Void,Never>?
 init(root:URL? = nil,preferences:UserDefaults = .standard) {
  self.preferences=preferences
  self.root=root ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("UniversalMac/Models",isDirectory:true)
  appleLocale=preferences.string(forKey:"appleSpeechLocale") ?? AppleSpeech.defaultLocale()
  appleReady=preferences.bool(forKey:"appleSpeechReady")
  tinyASRInsertion=preferences.string(forKey:"tinyASRInsertion").flatMap(TinyASRInsertion.init) ?? .words
  selectedID=preferences.string(forKey:"speechModelID") ?? SpeechModel.apple.id
  refreshApple()
 }
 var selected:SpeechModel { SpeechModel.catalog.first { $0.id==selectedID } ?? .apple }
 func folder(_ model:SpeechModel? = nil) -> URL { root.appendingPathComponent((model ?? selected).id,isDirectory:true) }
 func installed(_ model:SpeechModel) -> Bool {
  _ = revision
  if model.isApple { return appleReady }
  return model.files.allSatisfy { $0.optional || present($0,of:model) }
 }
 /// An installed model that lacks files added to it since the download.
 func outdated(_ model:SpeechModel) -> Bool { installed(model) && !model.files.allSatisfy { present($0,of:model) } }
 private func present(_ file:ModelFile,of model:SpeechModel) -> Bool {
  let attrs=try? FileManager.default.attributesOfItem(atPath:folder(model).appendingPathComponent(file.name).path)
  return (attrs?[.size] as? NSNumber)?.int64Value == file.bytes
 }
 var installed:Bool { installed(selected) }
 func select(_ model:SpeechModel) { guard !downloading,installed(model) else { return };selectedID=model.id;status="Selected: \(model.title)" }
 nonisolated static func hash(_ url:URL) throws -> String {
  let handle=try FileHandle(forReadingFrom:url);defer { try? handle.close() }
  var hash=SHA256()
  while let data=try handle.read(upToCount:1024*1024),!data.isEmpty { hash.update(data:data) }
  return hash.finalize().map { String(format:"%02x",$0) }.joined()
 }
 func install(_ model:SpeechModel? = nil) {
  guard !downloading else { return };let model=model ?? selected
  let updating=outdated(model)
  guard !installed(model) || updating else { select(model);return }
  if model.isApple { installApple();return }
  downloading=true;activeID=model.id;received=0;failures[model.id]=nil;status="";phase="Connecting…"
  let destination=folder(model)
  task=Task {
   let stage=root.appendingPathComponent(".download-"+UUID().uuidString,isDirectory:true)
   defer { try? FileManager.default.removeItem(at:stage);downloading=false;activeID=nil;revision += 1 }
   do {
    try FileManager.default.createDirectory(at:stage,withIntermediateDirectories:true)
    var finished:Int64=0
    for file in model.files {
     try Task.checkCancellation()
     let tmp:URL
     // An update downloads only what is missing.
     if updating,present(file,of:model) {
      tmp=stage.appendingPathComponent(".copy-"+file.name)
      try FileManager.default.copyItem(at:destination.appendingPathComponent(file.name),to:tmp)
     } else { tmp=try await fetch(file,after:finished) }
     defer { try? FileManager.default.removeItem(at:tmp) }
     phase="Checking SHA-256…"
     let digest=try await Task.detached { try Self.hash(tmp) }.value
     guard digest==file.sha256 else { throw AppFailure.message("SHA-256 mismatch: \(file.name)") }
     try Task.checkCancellation()
     try FileManager.default.moveItem(at:tmp,to:stage.appendingPathComponent(file.name))
     finished += file.bytes;received=finished
    }
    if FileManager.default.fileExists(atPath:destination.path) { try FileManager.default.removeItem(at:destination) }
    try FileManager.default.moveItem(at:stage,to:destination)
    if updating { status="Model updated" }
    else { selectedID=model.id;status="Model installed, verified and selected" }
   } catch {
    if error is CancellationError || (error as? URLError)?.code == .cancelled { status="Download cancelled" }
    else { failures[model.id]=error.localizedDescription }
   }
  }
 }
 /// Reports bytes as they arrive, and resumes after a dropped or stalled connection.
 private func fetch(_ file:ModelFile,after finished:Int64) async throws -> URL {
  guard let url=URL(string:file.remote) else { throw AppFailure.message("Model download failed") }
  var resume:Data?
  for attempt in 1... {
   let monitor=DownloadMonitor()
   let ticker=Task {
    while !Task.isCancelled {
     let bytes=monitor.received
     if bytes > 0 { received=finished+min(bytes,file.bytes);phase="Downloading…" }
     try? await Task.sleep(for:.milliseconds(200))
    }
   }
   defer { ticker.cancel() }
   do {
    let (tmp,response)=if let resume { try await Self.session.download(resumeFrom:resume,delegate:monitor) } else { try await Self.session.download(from:url,delegate:monitor) }
    let code=(response as? HTTPURLResponse)?.statusCode ?? 0
    guard code==200 || code==206 else {
     try? FileManager.default.removeItem(at:tmp)
     throw AppFailure.message(L("Model download failed")+" (HTTP \(code))")
    }
    return tmp
   } catch let error as URLError where error.code != .cancelled && attempt < 4 {
    resume=error.downloadTaskResumeData
    phase="Connection lost. Trying again…"
    try await Task.sleep(for:.seconds(attempt*2))
   }
  }
  throw AppFailure.message("Model download failed")
 }
 private nonisolated static let session:URLSession={
  let configuration=URLSessionConfiguration.default
  // Without data for this long, report a problem instead of waiting silently.
  configuration.timeoutIntervalForRequest=30
  configuration.urlCache=nil
  return URLSession(configuration:configuration)
 }()
 func verify() {
  guard !downloading else { return };let model=selected;let url=folder(model);downloading=true;status="Checking SHA-256…"
  task=Task {
   defer { downloading=false }
   do {
    for file in model.files where !file.optional || present(file,of:model) {
     let path=url.appendingPathComponent(file.name)
     let digest=try await Task.detached { try Self.hash(path) }.value
     guard digest==file.sha256 else { throw AppFailure.message("Damaged file: \(file.name)") }
    };status="All SHA-256 checksums match"
   } catch { status=error.localizedDescription }
  }
 }
 func delete(_ model:SpeechModel) throws {
  guard !downloading else { throw AppFailure.message("Wait for the download to finish") }
  try FileManager.default.removeItem(at:folder(model));revision += 1
  status="Model deleted. You can download it again."
 }
 func remove(_ model:SpeechModel? = nil) {
  guard !downloading else { return };let model=model ?? selected
  let alert=NSAlert();alert.messageText="Delete \(model.title)?";alert.informativeText="This frees \(model.size). You can download the model again.";alert.addButton(withTitle:L("Delete"));alert.addButton(withTitle:L("Cancel"))
  guard alert.runModal() == .alertFirstButtonReturn else { return }
  do { try delete(model) } catch { status=error.localizedDescription }
 }
}
