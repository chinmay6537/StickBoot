import AppKit
// Draws the app icon: a USB stick with a power symbol.
let out=URL(fileURLWithPath:CommandLine.arguments[1])
let S:CGFloat=1024
let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1024,pixelsHigh:1024,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
func round(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat)->NSBezierPath {NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)}
let tile=round(100,100,824,824,186)
NSGradient(starting:NSColor(srgbRed:0.10,green:0.62,blue:0.52,alpha:1),ending:NSColor(srgbRed:0.03,green:0.34,blue:0.36,alpha:1))!.draw(in:tile,angle:-90)
NSColor(white:0.80,alpha:1).setFill();round(412,640,200,170,22).fill()
NSColor(srgbRed:0.03,green:0.34,blue:0.36,alpha:1).setFill();round(452,700,44,52,6).fill();round(528,700,44,52,6).fill()
NSColor.white.setFill();round(352,214,320,452,64).fill()
let mark=NSBezierPath();mark.appendArc(withCenter:NSPoint(x:512,y:430),radius:84,startAngle:125,endAngle:55,clockwise:false)
mark.lineWidth=36;mark.lineCapStyle = .round
NSColor(srgbRed:0.05,green:0.47,blue:0.43,alpha:1).setStroke();mark.stroke()
let bar=NSBezierPath();bar.move(to:NSPoint(x:512,y:440));bar.line(to:NSPoint(x:512,y:540));bar.lineWidth=36;bar.lineCapStyle = .round;bar.stroke()
try! rep.representation(using:.png,properties:[:])!.write(to:out)
