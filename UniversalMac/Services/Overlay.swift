import AppKit
import QuartzCore

// The target window can extend into the space normally reserved for the Dock.
private final class WavePanel:NSPanel {
 override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect { frameRect }
}

@MainActor final class Overlay {
 var onStatus:((String)->Void)?
 private var panel:NSPanel?
 private var positionTimer:Timer?
 private var hideTask:Task<Void,Never>?
 private var notice:NSPanel?
 private var noticeTask:Task<Void,Never>?

 func show(_ text:String,persistent:Bool = false) { onStatus?(text) }
 /// Shows a short message above other windows without taking focus. Click it to dismiss.
 func notify(_ text:String,detail:Bool = false) {
  onStatus?(text)
  hide()
  let text = L(text)
  guard !text.isEmpty,let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
  let view = NoticeView(text:text,maxWidth:min(520,screen.visibleFrame.width-40)) { [weak self] in self?.hide() }
  let size = view.frame.size
  let frame = NSRect(x:screen.visibleFrame.midX-size.width/2,y:screen.visibleFrame.minY+28,width:size.width,height:size.height)
  let panel = Self.makePanel(frame:frame,view:view)
  panel.ignoresMouseEvents = false
  panel.hasShadow = true
  notice = panel
  NSAccessibility.post(element:NSApp as Any,notification:.announcementRequested,
                       userInfo:[.announcement:text,.priority:NSAccessibilityPriorityLevel.high.rawValue])
  let seconds = detail ? min(30,max(10,Double(text.count)/12)) : min(9,4+Double(text.count)/40)
  noticeTask = Task { [weak self] in
   do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
   self?.hide()
  }
 }
 /// Returns whether a message was visible.
 @discardableResult func hide()->Bool {
  noticeTask?.cancel()
  noticeTask = nil
  guard let notice else { return false }
  notice.orderOut(nil)
  notice.close()
  self.notice = nil
  return true
 }
 func showPreparingRecording(frame: @escaping @MainActor () -> NSRect?) {
  showWave(frame:frame)
 }

 func showRecording(frame: @escaping @MainActor () -> NSRect?) {
  if panel == nil { showWave(frame:frame) }
  (panel?.contentView as? RecordingWaveView)?.startRecording()
 }

 /// The wave follows the original dictation window without receiving input.
 private func showWave(frame: @escaping @MainActor () -> NSRect?) {
  hideRecording()
  guard let rect = waveFrame(in:frame()) else { return }
  let wave = RecordingWaveView(frame:NSRect(origin:.zero,size:rect.size))
  panel = Self.makePanel(frame:rect,view:wave)
  let timer = Timer(timeInterval:0.15,repeats:true) { [weak self] _ in
   MainActor.assumeIsolated {
    guard let self,let panel = self.panel else { return }
    guard let rect = self.waveFrame(in:frame()) else { return }
    if rect != panel.frame { panel.setFrame(rect,display:true) }
   }
  }
  positionTimer = timer
  RunLoop.main.add(timer,forMode:.common)
 }

 func updateRecordingLevel(_ level:Float) {
  (panel?.contentView as? RecordingWaveView)?.update(level:level)
 }

 static func placement(window:NSRect?,screen:NSRect)->NSRect {
  let visible = window?.intersection(screen) ?? .zero
  let anchor = visible.width >= 160 && visible.height >= 110 ? visible : screen
  let width = min(anchor.width * 0.92,anchor == screen ? 520 : 1000)
  return NSRect(x:anchor.midX-width/2,y:anchor.minY,width:width,height:min(92,anchor.height))
 }

 private func waveFrame(in window:NSRect?)->NSRect? {
  let pointer = NSEvent.mouseLocation
  let screens = NSScreen.screens
  let active = window.flatMap { rect in screens.first { $0.frame.contains(NSPoint(x:rect.midX,y:rect.midY)) } }
  guard let screen = active ?? screens.first(where:{ $0.frame.contains(pointer) }) ?? NSScreen.main else { return nil }
  return Self.placement(window:window,screen:window == nil ? screen.visibleFrame : screen.frame)
 }

 static func makePanel(frame:NSRect,view:NSView)->NSPanel {
  let panel = WavePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],
                      backing:.buffered,defer:false)
  panel.isReleasedWhenClosed = false
  panel.isOpaque = false
  panel.backgroundColor = .clear
  panel.hasShadow = false
  panel.hidesOnDeactivate = false
  panel.ignoresMouseEvents = true
  panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
  panel.level = .popUpMenu
  panel.contentView = view
  panel.orderFrontRegardless()
  if panel.frame != frame { panel.setFrame(frame,display:true) }
  return panel
 }

 func finishRecording() {
  guard hideTask == nil,let wave = panel?.contentView as? RecordingWaveView else { return }
  guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
   hideRecording()
   return
  }
  wave.fadeOut()
  hideTask = Task { [weak self] in
   do { try await Task.sleep(for:.seconds(RecordingWaveView.fadeOutDuration)) } catch { return }
   self?.hideRecording()
  }
 }

 func hideRecording() {
  hideTask?.cancel()
  hideTask = nil
  positionTimer?.invalidate()
  positionTimer = nil
  panel?.orderOut(nil)
  panel?.close()
  panel = nil
 }
}

@MainActor private final class NoticeView:NSVisualEffectView {
 private let onClick:()->Void
 init(text:String,maxWidth:CGFloat,onClick:@escaping ()->Void) {
  self.onClick = onClick
  let label = NSTextField(wrappingLabelWithString:text)
  label.font = .systemFont(ofSize:NSFont.systemFontSize)
  label.isSelectable = false
  label.maximumNumberOfLines = 16
  label.cell?.truncatesLastVisibleLine = true
  let insets = NSSize(width:18,height:12)
  label.preferredMaxLayoutWidth = maxWidth-insets.width*2
  let content = label.intrinsicContentSize
  super.init(frame:NSRect(x:0,y:0,width:ceil(content.width)+insets.width*2,height:ceil(content.height)+insets.height*2))
  material = .hudWindow
  state = .active
  wantsLayer = true
  layer?.cornerRadius = 14
  layer?.masksToBounds = true
  label.frame = bounds.insetBy(dx:insets.width,dy:insets.height)
  addSubview(label)
 }
 required init?(coder:NSCoder) { nil }
 override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
 override func hitTest(_ point:NSPoint)->NSView? { super.hitTest(point) == nil ? nil : self }
 override func mouseDown(with event:NSEvent) { onClick() }
}

private enum RecordingColors {
 static let monochrome = [
  NSColor.white.cgColor,NSColor(white:0.70,alpha:1).cgColor,
  NSColor(white:0.10,alpha:1).cgColor,NSColor(white:0.72,alpha:1).cgColor,
  NSColor.white.cgColor
 ]
 static let palette = [
  NSColor(srgbRed:0.29,green:0.67,blue:1,alpha:1).cgColor,
  NSColor(srgbRed:0.58,green:0.34,blue:1,alpha:1).cgColor,
  NSColor(srgbRed:0.98,green:0.34,blue:0.74,alpha:1).cgColor,
  NSColor(srgbRed:1,green:0.53,blue:0.37,alpha:1).cgColor,
  NSColor(srgbRed:0.27,green:0.89,blue:0.87,alpha:1).cgColor
 ]

 @MainActor static func animate(_ gradient:CAGradientLayer,colors:[CGColor]) {
  guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
  let motion = CAKeyframeAnimation(keyPath:"colors")
  motion.values = (0...colors.count).map { phase in
   (0...colors.count).map { colors[($0 + phase) % colors.count] }
  }
  motion.duration = 4.2
  motion.repeatCount = .infinity
  gradient.add(motion,forKey:"dictation-color-wave")
 }
}

@MainActor private final class RecordingWaveView:NSView {
 static let fadeOutDuration = 0.18
 private let paint = CALayer()
 private let gradient = CAGradientLayer()
 private let monochrome = CAGradientLayer()
 private let glow = CALayer()
 private let verticalFade = CAGradientLayer()
 private let taper = CAGradientLayer()
 private let curves = CALayer()
 // Overlapping masks approximate a soft falloff without a high-opacity core.
 private let haze:[(width:CGFloat,alpha:CGFloat)] = [
  (54,0.035),(46,0.045),(38,0.065),(30,0.085),
  (23,0.105),(17,0.125),(11,0.13),(6,0.10)
 ]
 private lazy var strokes = haze.map { _ in CAShapeLayer() }
 private let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
 private let preparingOpacity:Float = 0.62
 private var isRecording = false
 private var intensity:CGFloat = 0
 private var phase:CGFloat = 0

 override init(frame:NSRect) {
  super.init(frame:frame)
  wantsLayer = true
  monochrome.colors = RecordingColors.monochrome
  monochrome.opacity = preparingOpacity
  gradient.opacity = 0
  for layer in [monochrome,gradient] {
   layer.startPoint = CGPoint(x:0,y:0.5)
   layer.endPoint = CGPoint(x:1,y:0.5)
   paint.addSublayer(layer)
  }
  taper.colors = [NSColor.clear.cgColor,NSColor.white.cgColor,
                  NSColor.white.cgColor,NSColor.clear.cgColor]
  taper.locations = [0,0.2,0.8,1]
  taper.startPoint = CGPoint(x:0,y:0.5)
  taper.endPoint = CGPoint(x:1,y:0.5)
  layer?.mask = taper
  verticalFade.colors = taper.colors
  verticalFade.locations = [0,0.16,0.75,1]
  glow.mask = verticalFade
  layer?.addSublayer(glow)
  for (index,stroke) in strokes.enumerated() {
   stroke.fillColor = nil
   stroke.strokeColor = NSColor.white.withAlphaComponent(haze[index].alpha).cgColor
   stroke.lineWidth = haze[index].width
   stroke.lineCap = .round
   stroke.shadowColor = NSColor.white.cgColor
   stroke.shadowOpacity = 0.65
   stroke.shadowRadius = 9
   stroke.shadowOffset = .zero
   curves.addSublayer(stroke)
  }
  paint.mask = curves
  glow.addSublayer(paint)
 }

 required init?(coder:NSCoder) { nil }

 func startRecording() {
  guard !isRecording else { return }
  isRecording = true
  let palette = RecordingColors.palette
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  gradient.colors = palette + [palette[0]]
  CATransaction.commit()
  RecordingColors.animate(gradient,colors:palette)
  let duration = reducedMotion ? 0 : 0.22
  transitionOpacity(of:monochrome,to:0,duration:duration)
  transitionOpacity(of:gradient,to:1,duration:duration)
 }

 func fadeOut() {
  isRecording = false
  transitionOpacity(of:gradient,to:0,duration:Self.fadeOutDuration)
  transitionOpacity(of:monochrome,to:preparingOpacity,duration:Self.fadeOutDuration)
  transitionOpacity(of:paint,to:0,duration:Self.fadeOutDuration)
 }

 private func transitionOpacity(of layer:CALayer,to opacity:Float,duration:CFTimeInterval) {
  let current = layer.presentation()?.opacity ?? layer.opacity
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  layer.opacity = opacity
  CATransaction.commit()
  guard duration > 0 else { return }
  let animation = CABasicAnimation(keyPath:"opacity")
  animation.fromValue = current
  animation.toValue = opacity
  animation.duration = duration
  animation.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
  layer.add(animation,forKey:"wave-opacity")
 }

 func update(level:Float) {
  guard isRecording,!reducedMotion else { return }
  let target = CGFloat(max(0,min(1,level)))
  let rise = max(0,target-intensity)
  intensity += (target-intensity) * (target > intensity ? 0.88 : 0.49)
  phase += 0.035 + intensity*0.14 + rise*0.42
  updatePaths()
 }

 override func layout() {
  super.layout()
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  paint.frame = bounds
  monochrome.frame = bounds
  gradient.frame = bounds
  glow.frame = bounds
  verticalFade.frame = glow.bounds
  taper.frame = bounds
  curves.frame = bounds
  for stroke in strokes { stroke.frame = bounds }
  updatePaths()
  CATransaction.commit()
 }

 private func updatePaths() {
  guard bounds.width > 0 else { return }
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  let path = CGMutablePath()
  for step in 0...64 {
   let x = CGFloat(step)/64
   let envelope = sin(x * .pi)
   let harmonic = sin(x * .pi * 5 - phase)
   let amplitude = 2 + intensity*12
   let y = 10 + envelope * (7 + intensity*11 + harmonic*amplitude)
   let point = CGPoint(x:x*bounds.width,y:y)
   if step == 0 { path.move(to:point) }
   else { path.addLine(to:point) }
  }
  paint.opacity = Float(0.58 + 0.42*intensity)
  for stroke in strokes { stroke.path = path }
  CATransaction.commit()
 }
}
