import CoreGraphics
import Foundation
import ImageIO

func noiseImage(_ width: Int, _ height: Int, noiseOnly: Bool) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    if noiseOnly {
        arc4random_buf(context.data!, width * height * 4)
    } else {
        let teal = CGColor(srgbRed: 48 / 255, green: 176 / 255, blue: 199 / 255, alpha: 1)
        let orange = CGColor(srgbRed: 1, green: 149 / 255, blue: 0, alpha: 1)
        let gradient = CGGradient(colorsSpace: space, colors: [teal, orange] as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        var tile = [UInt8](repeating: 0, count: 256 * 256 * 4)
        arc4random_buf(&tile, tile.count)
        let noise = CGImage(width: 256, height: 256, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1024, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(tile) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        context.setAlpha(0.2)
        context.draw(noise, in: CGRect(x: 0, y: 0, width: 256, height: 256), byTiling: true)
    }
    return context.makeImage()!
}

func writePicture(_ dir: URL, _ name: String, _ width: Int, _ height: Int, _ type: String, _ properties: [CFString: Any], noiseOnly: Bool) {
    let url = dir.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, noiseImage(width, height, noiseOnly: noiseOnly), properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fatalError("\(name) not written") }
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    print("\(name): \(width)x\(height), \(size) bytes")
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let quality = [kCGImageDestinationLossyCompressionQuality: 0.9] as [CFString: Any]
let progressive = quality.merging([kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: true]]) { a, _ in a }
writePicture(dir, "baseline-48mp.jpg", 8000, 6000, "public.jpeg", quality, noiseOnly: false)
writePicture(dir, "progressive-24mp.jpg", 6000, 4000, "public.jpeg", progressive, noiseOnly: false)
writePicture(dir, "noise-20mb.png", 2600, 2600, "public.png", [:], noiseOnly: true)
writePicture(dir, "uncompressed-24mp.tiff", 6000, 4000, "public.tiff", [:], noiseOnly: false)
