// SPDX-License-Identifier: MIT
// Writes an A4 test page as PDF. usage: swift testpage.swift out.pdf
import AppKit

var box = CGRect(x: 0, y: 0, width: 595, height: 842)
let ctx = CGContext(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, mediaBox: &box, nil)!
ctx.beginPDFPage(nil)
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
    (s as NSString).draw(at: NSPoint(x: x, y: y),
                         withAttributes: [.font: NSFont(name: "Helvetica", size: size)!])
}
ctx.setStrokeColor(gray: 0, alpha: 1)
ctx.setLineWidth(1)
ctx.stroke(box.insetBy(dx: 36, dy: 36))  // 1/2 inch from every edge
text("printScanBro: Testseite", 60, 760, 24)
for (i, size) in [6, 8, 10, 12, 16].enumerated() {
    text("\(size) pt: Franz jagt im verwahrlosten Taxi quer durch Bayern. 0123",
         60, 720 - CGFloat(i) * 24, CGFloat(size))
}
text("Graustufen 0 bis 100 %", 60, 570, 11)
for i in 0...10 {
    let r = CGRect(x: 60 + CGFloat(i) * 43, y: 500, width: 43, height: 60)
    ctx.setFillColor(gray: 1 - CGFloat(i) / 10, alpha: 1)
    ctx.fill(r)
    text("\(i * 10)", r.minX + 12, 486, 9)
}
let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: [0, 1, 1, 1],
                          locations: [0, 1], count: 2)!
ctx.saveGState()
ctx.clip(to: CGRect(x: 60, y: 420, width: 473, height: 50))
ctx.drawLinearGradient(gradient, start: CGPoint(x: 60, y: 0), end: CGPoint(x: 533, y: 0), options: [])
ctx.restoreGState()
text("Linien 0,1 / 0,25 / 0,5 / 1 / 2 pt", 60, 390, 11)
for (i, w) in [0.1, 0.25, 0.5, 1, 2].enumerated() {
    ctx.setLineWidth(CGFloat(w))
    ctx.strokeLineSegments(between: [CGPoint(x: 60, y: 375 - i * 14), CGPoint(x: 533, y: 375 - i * 14)])
}
ctx.setLineWidth(0.5)
for r in stride(from: 10, through: 100, by: 10) {
    ctx.strokeEllipse(in: CGRect(x: 297 - r, y: 180 - r, width: 2 * r, height: 2 * r))
}
ctx.endPDFPage()
ctx.closePDF()
