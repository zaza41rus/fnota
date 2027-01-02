import AppKit
import ServiceManagement
import ApplicationServices
import OSLog
@MainActor @Observable final class AppState {
 let models:ModelStore
 var sleep = SleepController()
 let bridge = SelectionBridge()
 let overlay = Overlay()
 let audio = AudioCapture()
 let speech = GigaAMEngine()
 private var liveSpeech:(any LiveSession)?
 private var liveID:UUID?
 private var liveInsertedCount = 0
 private var liveInsertionBlocked = false
 private var liveInsertionUnconfirmed = false
 private var livePendingWords:[String] = []
 private var liveInsertionTask:Task<Void,Never>?
 private var batchModelFolder:URL?
 let translator = LocalTranslationEngine()
 let secondTranslator=LocalTranslationEngine()
 let captions = LiveCaptions()
 /// The language subtitles are translated into, or "none" to show the speech itself.
 var captionLanguage = UserDefaults.standard.string(forKey:"captionLanguage") ?? "" {
  didSet { UserDefaults.standard.set(captionLanguage,forKey:"captionLanguage") }
 }
 var captionTarget:String { captionLanguage.isEmpty ? uiLanguage : captionLanguage }
 var uiLanguage=UserDefaults.standard.string(forKey:"uiLanguage") ?? "en" { didSet { UserDefaults.standard.set(uiLanguage,forKey:"uiLanguage") } }
 var voiceEnabled:Bool { models.installed }
 var translationEnabled:Bool { !translationFolders.isEmpty && translationFolders.allSatisfy { (try? TranslationModels.inspect($0,calculateSize:false)) != nil } }
 var settingsPage="speech"
 private var lastAvailability:(Bool,Bool)?
 var extraTranslationFolders:[URL]=[]
 var translationFolders:[URL] { if let translationFolder { return [translationFolder]+extraTranslationFolders };return [] }
 var translationModels = TranslationModels()
 let browserTranslation = BrowserTranslation()
 let permissions=PermissionDiagnostics()
 var translationTask:Task<Void,Never>?
 private var lastSelection:(original:String,translated:String)?
 let shortcuts = GlobalShortcuts()
 let keyboardLayoutSwitcher = KeyboardLayoutSwitcher()
 var autoSwitchKeyboardLayout = UserDefaults.standard.bool(forKey:"autoSwitchKeyboardLayout") {
  didSet {
   UserDefaults.standard.set(autoSwitchKeyboardLayout,forKey:"autoSwitchKeyboardLayout")
   refreshKeyboardLayoutSwitcher()
  }
 }
 private(set) var keyboardLayoutNames:[String]=[]
 private(set) var keyboardLayoutSwitcherRunning = false
 private(set) var keyboardLayoutSwitcherPausedForRuSwitcher = false
 func refreshKeyboardLayoutSwitcher() {
  keyboardLayoutNames = LayoutSwitcher.automaticPair(from:LayoutSwitcher.installedLayouts()).map(LayoutSwitcher.sourceName)
  keyboardLayoutSwitcherPausedForRuSwitcher = autoSwitchKeyboardLayout && keyboardLayoutSwitcher.isRuSwitcherRunning
  if !standardFnotaRunning && autoSwitchKeyboardLayout && !keyboardLayoutSwitcherPausedForRuSwitcher && AXIsProcessTrusted() { keyboardLayoutSwitcher.start() }
  else { keyboardLayoutSwitcher.stop() }
  keyboardLayoutSwitcherRunning = keyboardLayoutSwitcher.isRunning
 }
 let voiceBinding = ShortcutBinding.voice
 let translationBinding = ShortcutBinding.translate
 let holdToTalk=true
 var startingRecording = false
 private var voiceHeld = false
 private var heldSession = false
 private var dictationCancelled = false
 private var dictationReleasedAt:TimeInterval?
 private var liveCaptureRunning = false
 private let dictationLog = Logger(subsystem:"local.safarilocalru.UniversalMac.CodexStats",category:"DictationTiming")
 private var captureStartedAt:TimeInterval?
 private var translating = false
 var recording = false
 var processing = false
 var message = "Ready"
 var shortcutErrors:[String] = []
 private(set) var customShortcuts = Dictionary(uniqueKeysWithValues:ConfigurableShortcut.allCases.map {
  ($0,ShortcutBinding.load($0.preferenceKey,default:$0.defaultBinding))
 })
 var loginEnabled = false
 var loginNeedsApproval = false
 private var lastAXTrusted = AXIsProcessTrusted()
 private var systemObserver:NSObjectProtocol?
 private var layoutAppObservers:[NSObjectProtocol]=[]
 var translationFolder:URL? { didSet { UserDefaults.standard.set(translationFolder,forKey:"translationFolder") } }
 init(models:ModelStore=ModelStore()) {
  self.models=models
  let saved=UserDefaults.standard.url(forKey:"translationFolder")
  if let saved,(try? TranslationModels.inspect(saved)) != nil { translationFolder=saved }
  else { translationFolder=nil }
  let extraPaths=UserDefaults.standard.stringArray(forKey:"translationExtraFolders") ?? []
  extraTranslationFolders=extraPaths.map { URL(fileURLWithPath:$0) }.filter { (try? TranslationModels.inspect($0,calculateSize:false)) != nil }
  if extraTranslationFolders.count != extraPaths.count { translationFolder=nil;extraTranslationFolders=[] }

 }
 private nonisolated static let standardFnotaID = "local.safarilocalru.UniversalMac"
 static func importStandardFeatureSettings() {
  let destination = UserDefaults.standard
  let migrationKey = "importedStandardFeatureSettingsV1"
  guard !destination.bool(forKey:migrationKey) else { return }
  defer { destination.set(true,forKey:migrationKey) }
  guard let source = UserDefaults(suiteName:standardFnotaID) else { return }

  let keys = ["speechModelID","autoSwitchKeyboardLayout"] + ConfigurableShortcut.allCases.map(\.preferenceKey)
  for key in keys where destination.object(forKey:key) == nil {
   if let value = source.object(forKey:key) { destination.set(value,forKey:key) }
  }
  guard destination.object(forKey:"translationFolder") == nil,
        let primary = source.url(forKey:"translationFolder"),
        (try? TranslationModels.inspect(primary)) != nil else { return }
  let extra = source.stringArray(forKey:"translationExtraFolders") ?? []
  let validExtra = extra.filter { (try? TranslationModels.inspect(URL(fileURLWithPath:$0))) != nil }
  guard extra.count == validExtra.count else { return }
  destination.set(primary,forKey:"translationFolder")
  destination.set(validExtra,forKey:"translationExtraFolders")
 }
 private var standardFnotaRunning = false
 private var editionObservers:[NSObjectProtocol] = []
 private var servicesStarted = false

 private func refreshShortcutOwnership() {
  let running = !NSRunningApplication.runningApplications(withBundleIdentifier:Self.standardFnotaID).isEmpty
  guard running != standardFnotaRunning else { return }
  standardFnotaRunning = running
  reconnectShortcuts()
  refreshKeyboardLayoutSwitcher()
 }
 func startServices() {
  guard !servicesStarted else { return };servicesStarted = true
  if UserDefaults.standard.bool(forKey:"keepAwakeEnabled") { sleep.start() }
  captions.route = { [weak self] language in
   guard let self,self.captionTarget != "none" else { return [] }
   return self.translationModels.route(from:language,to:self.captionTarget)
  }
  captions.paused = { [weak self] in self.map { $0.recording || $0.startingRecording || $0.processing } ?? false }
  captions.onProblem = { [weak self] text in self?.overlay.notify(text) }
  overlay.onStatus = { [weak self] text in self?.message = text }
  shortcuts.onAction = { [weak self] id,down in
   guard let self else { return }
   if id == 1,self.voiceEnabled {
    if self.voiceBinding.isFn || self.holdToTalk {
     self.voiceHeld = down
     if down { self.heldSession = true; Task { await self.beginRecording() } }
     else if self.heldSession {
      if self.dictationReleasedAt == nil {
       self.dictationReleasedAt = ProcessInfo.processInfo.systemUptime
      }
      self.overlay.finishRecording()
      if self.startingRecording { self.stopLiveCapture() }
      if self.recording { Task { await self.toggleRecording() } }
     }
    } else if down { self.heldSession = false; Task { await self.toggleRecording() } }
   }
   if id == 2,down,self.translationEnabled { self.translateContext() }
   if down {
    switch self.shortcuts.configurableAction(for:id) {
    case .awake: self.setAwake(!self.sleep.enabled)
    case .keyboardLayout: self.autoSwitchKeyboardLayout.toggle()
    case nil: break
    }
   }
  }
  audio.onInterrupted = { [weak self] in self?.microphoneLost() }
  shortcuts.onVoiceCancel = { [weak self] in self?.cancelDictation() }
  standardFnotaRunning = !NSRunningApplication.runningApplications(withBundleIdentifier:Self.standardFnotaID).isEmpty
  reconnectShortcuts()
  refreshSystemState()
  editionObservers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map { name in
   NSWorkspace.shared.notificationCenter.addObserver(forName:name,object:nil,queue:.main) { [weak self] event in
    guard (event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Self.standardFnotaID else { return }
    Task { @MainActor in self?.refreshShortcutOwnership() }
   }
  }
  layoutAppObservers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map { notification in
   NSWorkspace.shared.notificationCenter.addObserver(forName:notification,object:nil,queue:.main) { [weak self] event in
    guard (event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.ruswitcher.app" else { return }
    Task { @MainActor in self?.refreshKeyboardLayoutSwitcher() }
   }
  }
  systemObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] _ in
   Task { @MainActor in
    self?.keyboardLayoutSwitcher.reset()
    self?.refreshSystemState()
   }
  }
 }
 /// Returns false when the speech model has to be downloaded first.
 func setCaptions(_ enabled:Bool)->Bool {
  guard enabled else { captions.stop();return true }
  guard models.installed(.tinyASR) else {
   overlay.notify("Subtitles use the TinyASR model. Download it in Settings → Dictation.")
   return false
  }
  translationModels.refreshInstalled()
  captions.start(folder:models.folder(.tinyASR))
  return true
 }
 func setAwake(_ enabled:Bool) {
  if enabled { sleep.clearApplication();sleep.setDuration(121) }
  else { sleep.stop() }
 }

 func setShortcut(_ binding:ShortcutBinding,for action:ConfigurableShortcut)->Bool {
  guard !standardFnotaRunning else { return false }
  if let current = customShortcuts[action],current.keyCode == binding.keyCode,current.modifiers == binding.modifiers { return true }
  guard shortcuts.register(binding,for:action) else { return false }
  customShortcuts[action] = binding
  binding.save(action.preferenceKey)
  return true
 }

 func refreshSystemState() {
  refreshKeyboardLayoutSwitcher()
  let voice = voiceEnabled, translation = translationEnabled
  permissions.refresh(voice:voice,translation:translation)
  let status=SMAppService.mainApp.status
  loginEnabled = status == .enabled || status == .requiresApproval
  loginNeedsApproval = status == .requiresApproval
  let trusted=AXIsProcessTrusted()
  if !recording,!startingRecording,!processing,(trusted != lastAXTrusted || (trusted && !shortcutErrors.isEmpty) || lastAvailability?.0 != voice || lastAvailability?.1 != translation) {
   lastAXTrusted=trusted;reconnectShortcuts()
  }
 }
 func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
 func reconnectShortcuts() {
  lastAvailability=(voiceEnabled,translationEnabled)
  if standardFnotaRunning {
   shortcuts.unregister()
   shortcutErrors=[]
   return
  }
  shortcutErrors=shortcuts.register(voice:voiceBinding,translation:translationBinding,voiceEnabled:voiceEnabled,translationEnabled:translationEnabled,custom:customShortcuts)
 }
 func beginRecording() async {
  if heldSession && !voiceHeld { return }
  guard !recording,!startingRecording,!processing else { return }
  guard models.installed else { overlay.notify("Install a dictation model in Settings → Models"); return }
  startingRecording = true
  dictationReleasedAt = nil
  dictationCancelled = false
  captureStartedAt = nil
  let requestedAt = ProcessInfo.processInfo.systemUptime
  defer { startingRecording = false }
  if translating { translationTask?.cancel(); await translationTask?.value }
  guard dictationReleasedAt == nil else { return }
  let model = models.selected
  let folder = models.folder(model)
  await bridge.prepareDictationTarget(live:models.dictationMode(model) == .live)
  guard dictationReleasedAt == nil else { return }
  overlay.showPreparingRecording { [weak bridge] in bridge?.dictationWindowFrame() }
  let level:@Sendable (Float)->Void = { [weak overlay] level in
   Task { @MainActor in overlay?.updateRecordingLevel(level) }
  }
  do {
   if models.dictationMode(model) == .live {
    let id = UUID()
    let update:@Sendable ([String])->Void = { [weak self] words in
     Task { @MainActor [weak self] in
      guard let self,self.liveID == id else { return }
      self.queueLiveWords(words)
     }
    }
    let live:any LiveSession
    let ready:AsyncThrowingStream<Void,Error>
    if model.isApple {
     let session = AppleLiveSession(onUpdate:update)
     ready = session.prepare(locale:models.appleLocale)
     live = session
    } else {
     let session = LiveSpeechSession(onUpdate:update)
     ready = session.prepare(model:model,folder:folder,insertion:models.tinyASRInsertion)
     live = session
    }
    liveID = id
    liveInsertedCount = 0
    liveInsertionBlocked = false
    liveInsertionUnconfirmed = false
    livePendingWords = []
    try await audio.start(live:live,level:level)
    liveCaptureRunning = true
    captureDidStart(requestedAt:requestedAt,live:true)
    if dictationReleasedAt != nil { stopLiveCapture() }
    do {
     for try await _ in ready {}
    } catch {
     stopLiveCapture()
     throw error
    }
    liveSpeech = live
   } else {
    try await audio.start(level:level)
    captureDidStart(requestedAt:requestedAt,live:false)
    batchModelFolder = folder
   }
   recording = true; startingRecording = false
   message = liveSpeech != nil ? "Listening and inserting…" : heldSession ? "Recording · release \(voiceBinding.label) to insert text" : "Recording · press \(voiceBinding.label) to stop"
   overlay.show(message,persistent:true)
   if dictationReleasedAt != nil || (heldSession && !voiceHeld) { await toggleRecording() }
  } catch {
   liveID = nil
   captureStartedAt = nil
   overlay.hideRecording()
   overlay.notify(error.localizedDescription)
  }
 }
 func toggleRecording() async {
  guard !processing else { return }
  if recording {
   overlay.finishRecording()
   if dictationCancelled { await discardDictation(); return }
   let stoppedAt = dictationReleasedAt ?? ProcessInfo.processInfo.systemUptime
   defer { dictationLog.info("Stop to final result: \(Int((ProcessInfo.processInfo.systemUptime - stoppedAt) * 1000), privacy: .public) ms") }
   if let live = liveSpeech {
    await finishLiveDictation(live)
    return
   }
   recording = false; processing = true; message = "Recognizing locally…"; overlay.show(message,persistent:true)
   do {
    let file = try audio.stop(); defer { try? FileManager.default.removeItem(at:file) }
    guard let folder = batchModelFolder else { throw AppFailure.message("Recording has not started") }
    let text = try await speech.transcribe(file:file,modelFolder:folder)
    if text.isEmpty { overlay.notify("No speech detected") }
    else {
     let insertion = bridge.dictationText(text)
     NSPasteboard.general.clearContents();NSPasteboard.general.setString(insertion,forType:.string)
     switch await bridge.pasteFinal(insertion) {
     case .inserted: message = "Text inserted and copied"
     case .deferred: overlay.notify("Dictation copied · Paste with ⌘V")
     case .unconfirmed: overlay.notify("Check insertion · Dictation copied")
     }
    }
   } catch { overlay.notify(error.localizedDescription) }
   batchModelFolder = nil
   processing = false
  } else { heldSession = false; await beginRecording() }
 }

 /// Fn turned out to be part of a key combination. Stop without recognizing or inserting.
 private func cancelDictation() {
  voiceHeld = false
  guard heldSession,startingRecording || recording else { return }
  dictationCancelled = true
  if dictationReleasedAt == nil { dictationReleasedAt = ProcessInfo.processInfo.systemUptime }
  overlay.finishRecording()
  if startingRecording { stopLiveCapture() }
  if recording { Task { await self.toggleRecording() } }
 }

 private func discardDictation() async {
  recording = false
  processing = true
  if let live = liveSpeech {
   liveID = nil
   liveInsertionBlocked = true
   stopLiveCapture()
   _ = await live.finish()
   await liveInsertionTask?.value
   livePendingWords = []
   liveSpeech = nil
  } else {
   if let file = try? audio.stop() { try? FileManager.default.removeItem(at:file) }
   batchModelFolder = nil
  }
  processing = false
  message = "Ready"
 }

 private func captureDidStart(requestedAt:TimeInterval,live:Bool) {
  let now = ProcessInfo.processInfo.systemUptime
  captureStartedAt = now
  dictationLog.info("Request to capture start (live: \(live, privacy: .public)): \(Int((now - requestedAt) * 1000), privacy: .public) ms")
  guard dictationReleasedAt == nil, !heldSession || voiceHeld else { return }
  overlay.showRecording { [weak bridge] in bridge?.dictationWindowFrame() }
 }

 /// No microphone is left. Keep what was already said.
 private func microphoneLost() {
  guard startingRecording || recording else { return }
  if dictationReleasedAt == nil { dictationReleasedAt = ProcessInfo.processInfo.systemUptime }
  overlay.finishRecording()
  overlay.notify("Microphone disconnected. Recognizing what was recorded.")
  if startingRecording { stopLiveCapture() }
  if recording { Task { await toggleRecording() } }
 }

 private func stopLiveCapture() {
  guard liveCaptureRunning else { return }
  audio.stopCapture()
  liveCaptureRunning = false
 }

 private func queueLiveWords(_ words:[String]) {
  guard !liveInsertionBlocked else { return }
  if words.count > livePendingWords.count { livePendingWords = words }
  guard livePendingWords.count > liveInsertedCount else { return }
  guard liveInsertionTask == nil else { return }
  liveInsertionTask = Task {
   defer { liveInsertionTask = nil }
   var deferredAttempts = 0
   while !liveInsertionBlocked,livePendingWords.count > liveInsertedCount {
    let words = livePendingWords
    let text = words.dropFirst(liveInsertedCount).joined(separator:" ")
    switch await bridge.insertLiveDictation(text,continuation:liveInsertedCount > 0) {
    case .inserted:
     if liveInsertedCount == 0,let captureStartedAt {
      dictationLog.info("Capture start to first live insertion: \(Int((ProcessInfo.processInfo.systemUptime - captureStartedAt) * 1000), privacy: .public) ms")
     }
     liveInsertedCount = words.count
     deferredAttempts = 0
    case .deferred:
     deferredAttempts += 1
     if deferredAttempts >= 3 {
      if livePendingWords.count > words.count { deferredAttempts = 0 }
      else { return }
     }
     try? await Task.sleep(for:.milliseconds(300))
    case .unconfirmed:
     liveInsertionBlocked = true
     liveInsertionUnconfirmed = true
    }
   }
  }
 }

 private func finishLiveDictation(_ live:any LiveSession) async {
  recording = false
  processing = true
  liveID = nil
  stopLiveCapture()
  overlay.show("Finishing dictation…",persistent:true)
  let words = await live.finish()
  queueLiveWords(words)
  await liveInsertionTask?.value
  let text = words.joined(separator:" ")
  let remaining = words.dropFirst(liveInsertedCount).joined(separator:" ")
  livePendingWords = []
  var pastedRemaining = false
  if !text.isEmpty {
   NSPasteboard.general.clearContents()
   let clipboard = remaining.isEmpty ? text : liveInsertedCount > 0 ? " " + remaining : bridge.dictationText(remaining)
   NSPasteboard.general.setString(clipboard,forType:.string)
   if !remaining.isEmpty,!liveInsertionUnconfirmed {
    switch await bridge.pasteFinal(clipboard) {
    case .inserted: pastedRemaining = true
    case .deferred: break
    case .unconfirmed: liveInsertionUnconfirmed = true
    }
   }
  }
  var complete = text
  var correction = SelectionBridge.LiveInsertion.deferred
  if !text.isEmpty,remaining.isEmpty || pastedRemaining,!liveInsertionUnconfirmed,!live.interrupted,
     let better = await live.refine(),better != text,DictationCorrection.plausible(better,for:text) {
   correction = await bridge.correctDictation(better)
   complete = better
   NSPasteboard.general.clearContents()
   NSPasteboard.general.setString(better,forType:.string)
  }
  message = text.isEmpty ? "No speech detected" : remaining.isEmpty || pastedRemaining ? "Text inserted and copied" : "Remaining dictation copied. Paste with ⌘V."
  if bridge.sentWithoutReadback && !text.isEmpty {
   NSPasteboard.general.clearContents()
   NSPasteboard.general.setString(complete,forType:.string)
   message = "Check insertion. Full dictation copied."
  } else if correction == .unconfirmed {
   message = "Check insertion. Full dictation copied."
  } else if liveInsertionUnconfirmed {
   message = "Check insertion before pasting. Unconfirmed words copied."
  }
  if live.interrupted { message = "Recognition stopped. Only words recognized before the interruption were recovered." }
  liveSpeech = nil
  processing = false
  if message != "Text inserted and copied" { overlay.notify(message) }
 }

 func login(_ enabled:Bool) {
  do {
   if enabled { if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() } }
   else { try SMAppService.mainApp.unregister() }
   refreshSystemState()
   message = loginNeedsApproval ? "Approve login launch in macOS Settings" : "Login launch updated"
  } catch { refreshSystemState();message = error.localizedDescription }
 }

 func activateTranslationModel(_ folder:URL) async { await activateTranslationRoute([folder]) }
 func activateTranslationRoute(_ folders:[URL]) async {
  guard !folders.isEmpty,folders.count<=2 else { return }
  let previous=translationTask;previous?.cancel();await previous?.value
  await translator.unload();await secondTranslator.unload()
  translationFolder=folders[0];extraTranslationFolders=Array(folders.dropFirst())
  UserDefaults.standard.set(extraTranslationFolders.map(\.path),forKey:"translationExtraFolders")
  message="Translation model selected"
 }
 private func translate(_ text:String,folders:[URL]) async throws -> String {
  guard let first=folders.first else { throw AppFailure.message("Install a translation model in Settings → Models") }
  var output=try await translator.translate(text,folder:first)
  if folders.count>1 { output=try await secondTranslator.translate(output,folder:folders[1]) }
  return output
 }
 func removeTranslationModel(_ folder:URL) {
  guard !recording,!startingRecording,!processing,!translationModels.busy else { return }
  let alert=NSAlert();alert.messageText=L("Delete translation model?");alert.informativeText=L("Model files will be deleted. You can download them again.");alert.addButton(withTitle:L("Delete"));alert.addButton(withTitle:L("Cancel"))
  guard alert.runModal() == .alertFirstButtonReturn else { return }
  translationModels.busy=true
  Task {
   defer { translationModels.busy=false }
   translationTask?.cancel();await translationTask?.value;await translator.unload();await secondTranslator.unload()
   do {
    try translationModels.delete(folder)
    if translationFolders.contains(folder) { translationFolder=nil;extraTranslationFolders=[];UserDefaults.standard.removeObject(forKey:"translationExtraFolders") }
    message="Translation model deleted"
   } catch { translationModels.status=error.localizedDescription }
  }
 }
 func translateContext() {
  guard translationEnabled else { return }
  guard !recording,!startingRecording,!processing else { overlay.notify("Wait for dictation to finish"); return }
  if translating { translationTask?.cancel(); overlay.show("Stopping translation and restoring original…"); return }
  bridge.captureTarget()
  let text = bridge.selectedText() ?? ""
  // Browser DOM handles selection boundaries, inline formatting, and original restoration.
  if browserTranslation.isBrowser && (!bridge.canInsert || text.isEmpty) { translatePage(); return }
  guard !text.isEmpty else { overlay.notify("Select text in this application. Full-page translation is available in Safari and Chrome."); return }
  if let lastSelection,text == lastSelection.translated {
   if bridge.insert(lastSelection.original,selectInserted:true) { self.lastSelection = nil; overlay.show("Original selection restored"); return }
  }
  if let lastSelection,text == lastSelection.original,!bridge.canInsert,overlay.hide() { self.lastSelection = nil; return }
  let folders=translationFolders
  guard !folders.isEmpty else { overlay.notify("Install a translation model in Settings → Models"); return }
  translating = true
  translationTask = Task {
   defer { translating = false }
   do {
    let translated = try await translate(text,folders:folders); try Task.checkCancellation()
    let replaced = bridge.selectedText() == text && bridge.insert(translated,selectInserted:true)
    lastSelection = (text,translated)
    if replaced { message = "Selection translated" }
    else { overlay.notify(translated,detail:true) }
   } catch is CancellationError { overlay.notify("Translation cancelled") }
   catch { overlay.notify(error.localizedDescription) }
  }
 }
 func translatePage(browserName:String? = nil) {
  guard translationEnabled else { return }
  guard !recording,!startingRecording,!processing else { overlay.notify("Wait for dictation to finish"); return }
  if translating { translationTask?.cancel(); return }
  let folders=translationFolders
  guard !folders.isEmpty else { overlay.notify("Install a translation model in Settings → Models"); return }
  let browser = browserName ?? NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
  translating = true
  translationTask = Task {
   defer { translating = false }
   var started = false
   do {
    let request = try await browserTranslation.begin(browserName:browser)
    if request.restored { message = request.selection ? "Original selection restored" : "Original page restored"; return }
    guard !request.items.isEmpty else { overlay.notify("No text available for translation"); return }
    started = true
    for (i,item) in request.items.enumerated() {
     try Task.checkCancellation()
     // Line breaks in HTML source are only spaces.
     let source = item.text.split(whereSeparator:\.isWhitespace).joined(separator:" ")
     let text = try await translate(source,folders:folders)
     try Task.checkCancellation(); try await browserTranslation.apply(id:item.id,text:text)
     message = "Translating: \(i+1) / \(request.items.count)"
    }
    await browserTranslation.finish(); message = request.selection ? "Selection translated" : "Page translated"
   } catch {
    let restored = started ? await browserTranslation.rollback() : true
    if error is CancellationError { overlay.notify(restored ? "Translation cancelled, original restored" : "Translation cancelled") }
    else { overlay.notify(error.localizedDescription) }
   }
  }
 }
}
