import AppKit
@main struct StatusLimitsImageSmoke {
 @MainActor static func main() throws {
  _ = NSApplication.shared
  let codex = StatusLimitsImage.Item(service:.codex,label:"97"),claude = StatusLimitsImage.Item(service:.claude,label:"69")
  let both = StatusLimitsImage.make([codex,claude],awake:false)
  precondition(!both.isTemplate && both.size.width > StatusLimitsImage.make([codex],awake:false).size.width*2)
  // Preview: light menu bar, dark menu bar and Keep awake, with one and two services.
  let cell = NSSize(width:110,height:30),scale:CGFloat = 4
  let sets = [[codex,claude],[codex],[claude],[StatusLimitsImage.Item(service:.codex,label:"1:05"),claude]]
  let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(cell.width*4*scale),pixelsHigh:Int(cell.height*3*scale),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
  rep.size = NSSize(width:cell.width*4,height:cell.height*3)
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
  for row in 0..<3 {
   NSAppearance(named:row == 1 ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
    (row == 1 ? NSColor(white:0.12,alpha:1) : NSColor(white:0.93,alpha:1)).setFill()
    NSRect(x:0,y:CGFloat(row)*cell.height,width:cell.width*4,height:cell.height).fill()
    for (column,items) in sets.enumerated() {
     let image = StatusLimitsImage.make(items,awake:row == 2)
     let origin = NSPoint(x:CGFloat(column)*cell.width+(cell.width-image.size.width)/2,y:CGFloat(row)*cell.height+(cell.height-image.size.height)/2)
     let frame = NSRect(origin:origin,size:image.size)
     if row == 2 {
      NSColor.systemBlue.setFill()
      NSBezierPath(roundedRect:frame.insetBy(dx:-8,dy:-3),xRadius:11,yRadius:11).fill()
     }
     image.draw(in:frame)
    }
   }
  }
  NSGraphicsContext.current?.flushGraphics()
  if CommandLine.arguments.count > 1 { try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1])) }
  print("PASS menu bar limits image")
 }
}
