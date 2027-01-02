import AppKit

/// Subtitles at the bottom of the screen. Clicks pass through to the application below.
@MainActor final class CaptionStrip {
 private static let font = NSFont.systemFont(ofSize:22,weight:.medium)
 private static let inset = NSSize(width:22,height:12)
 private let label = NSTextField(labelWithString:"")
 private var panel:NSPanel?
 private var hideTask:Task<Void,Never>?

 /// Shows the last lines of the text, and hides them if nothing new comes.
 func show(_ paragraphs:[String],lines:Int = 2,seconds:Double = 7) {
  guard let screen = NSScreen.main else { return }
  let area = screen.visibleFrame
  let width = min(900,area.width*0.8)
  let inner = Double(width-Self.inset.width*2)
  let text = CaptionLines.last(lines,of:paragraphs,width:inner) { line in
   Double((line as NSString).size(withAttributes:[.font:Self.font]).width)
  }.joined(separator:"\n")
  guard !text.isEmpty else { return }
  let panel = self.panel ?? makePanel()
  self.panel = panel
  if label.stringValue != text { label.stringValue = text }
  let height = ceil(label.intrinsicContentSize.height)
  let frame = NSRect(x:area.midX-width/2,y:area.minY+36,width:width,height:height+Self.inset.height*2)
  if panel.frame != frame { panel.setFrame(frame,display:true) }
  label.frame = NSRect(x:Self.inset.width,y:Self.inset.height,width:width-Self.inset.width*2,height:height)
  if !panel.isVisible { panel.orderFrontRegardless() }
  hideTask?.cancel()
  hideTask = Task { [weak panel] in
   do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
   panel?.orderOut(nil)
  }
 }

 func close() {
  hideTask?.cancel()
  hideTask = nil
  panel?.orderOut(nil)
  panel?.close()
  panel = nil
 }

 private func makePanel()->NSPanel {
  let view = NSView()
  view.wantsLayer = true
  view.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
  view.layer?.cornerRadius = 12
  label.font = Self.font
  label.textColor = .white
  label.maximumNumberOfLines = 0
  label.lineBreakMode = .byClipping
  view.addSubview(label)
  return Overlay.makePanel(frame:NSRect(x:0,y:0,width:100,height:50),view:view)
 }
}
