import AppKit
import CoreImage.CIFilterBuiltins

enum PairingQR {
  static func image(for text: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    // Keep the four-module quiet zone even when the sheet uses a dark appearance.
    let canvas = CIImage(color: .white).cropped(to: output.extent.insetBy(dx: -4, dy: -4))
    let scaled = output.composited(over: canvas).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    guard let bitmap = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: bitmap, size: NSSize(width: bitmap.width, height: bitmap.height))
  }
}
