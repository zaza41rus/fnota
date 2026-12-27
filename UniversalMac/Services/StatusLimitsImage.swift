import AppKit

/// Remaining limits for the menu bar: a dot per service, black for Codex and orange for Claude.
enum StatusLimitsImage {
 enum Service:String { case codex,claude }
 struct Item:Equatable { let service:Service;let label:String }

 /// Colors resolve when the menu bar draws the image, so it follows light and dark menu bars.
 static func make(_ items:[Item],awake:Bool)->NSImage {
  let font = NSFont.monospacedDigitSystemFont(ofSize:12,weight:.semibold)
  let dot:CGFloat = 7,gap:CGFloat = 4,spacing:CGFloat = 7,height:CGFloat = 16
  let widths = items.map { ceil(($0.label as NSString).size(withAttributes:[.font:font]).width) }
  let width = widths.reduce(0) { $0+dot+gap+$1 }+CGFloat(max(0,items.count-1))*(spacing*2+1)
  let image = NSImage(size:NSSize(width:width,height:height),flipped:false) { _ in
   let dark = NSAppearance.currentDrawing().bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
   let text:NSColor = awake || dark ? .white : .black
   var x:CGFloat = 0
   for (index,item) in items.enumerated() {
    if index > 0 {
     text.withAlphaComponent(0.45).setFill()
     NSRect(x:x+spacing,y:3,width:1,height:height-6).fill()
     x += spacing*2+1
    }
    let circle = NSRect(x:x,y:(height-dot)/2,width:dot,height:dot)
    (item.service == .codex ? NSColor.black : NSColor.systemOrange).setFill()
    NSBezierPath(ovalIn:circle).fill()
    if item.service == .codex,dark,!awake {
     // A black dot needs an outline on a dark menu bar.
     NSColor.white.setStroke()
     let outline = NSBezierPath(ovalIn:circle.insetBy(dx:0.5,dy:0.5))
     outline.lineWidth = 1
     outline.stroke()
    }
    x += dot+gap
    // Center the digits rather than the line box.
    (item.label as NSString).draw(at:NSPoint(x:x,y:(height-font.capHeight)/2+font.descender),withAttributes:[.font:font,.foregroundColor:text])
    x += widths[index]
   }
   return true
  }
  image.isTemplate = false
  return image
 }
}
