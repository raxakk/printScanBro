// SPDX-License-Identifier: MIT
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ScanImage {
    public func cgImage() throws -> CGImage {
        // 1 bit data uses 1 = black, so its sample values are inverted.
        let decode: [CGFloat]? = mode == .blackAndWhite ? [1, 0] : nil
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(
                width: width, height: height,
                bitsPerComponent: mode == .blackAndWhite ? 1 : 8,
                bitsPerPixel: mode == .color ? 24 : (mode == .gray ? 8 : 1),
                bytesPerRow: bytesPerRow,
                space: mode == .color ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider, decode: decode, shouldInterpolate: true, intent: .defaultIntent)
        else { throw ScanError("The picture cannot be created.") }
        return image
    }

    /// File data in the given type: PNG, JPEG, TIFF or PDF.
    public func encoded(as type: UTType) throws -> Data {
        let image = try cgImage()
        let data = NSMutableData()
        if type == .pdf {
            var box = CGRect(x: 0, y: 0, width: Double(width) / Double(xdpi) * 72,
                             height: Double(height) / Double(ydpi) * 72)
            guard let consumer = CGDataConsumer(data: data),
                  let context = CGContext(consumer: consumer, mediaBox: &box, nil)
            else { throw ScanError("The PDF cannot be created.") }
            context.beginPDFPage(nil)
            context.draw(image, in: box)
            context.endPDFPage()
            context.closePDF()
            return data as Data
        }
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw ScanError("This file format is not supported.") }
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: xdpi, kCGImagePropertyDPIHeight: ydpi,
            kCGImageDestinationLossyCompressionQuality: 0.9,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ScanError("The file cannot be written.") }
        return data as Data
    }
}
