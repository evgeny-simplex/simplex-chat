import CoreGraphics
import Foundation
import ImageIO

func fillNoise(_ bytes: UnsafeMutableRawPointer, _ count: Int) {
    var state: UInt64 = 0x5349_4D50_4C45_58
    let words = bytes.bindMemory(to: UInt64.self, capacity: count / 8)
    for i in 0 ..< count / 8 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        words[i] = z ^ (z >> 31)
    }
}

func noiseImage(_ width: Int, _ height: Int, noiseOnly: Bool) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    if noiseOnly {
        fillNoise(context.data!, width * height * 4)
    } else {
        let teal = CGColor(srgbRed: 48 / 255, green: 176 / 255, blue: 199 / 255, alpha: 1)
        let orange = CGColor(srgbRed: 1, green: 149 / 255, blue: 0, alpha: 1)
        let gradient = CGGradient(colorsSpace: space, colors: [teal, orange] as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        var tile = [UInt8](repeating: 0, count: 256 * 256 * 4)
        tile.withUnsafeMutableBytes { fillNoise($0.baseAddress!, $0.count) }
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

func writeAnimation(_ dir: URL, _ name: String, _ side: Int, _ frames: Int) {
    let url = dir.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames, nil)!
    CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for frame in 0 ..< frames {
        CGImageDestinationAddImage(destination, noiseImage(side, side, noiseOnly: frame % 2 == 1), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
    }
    guard CGImageDestinationFinalize(destination) else { fatalError("\(name) not written") }
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    print("\(name): \(side)x\(side), \(frames) frames, \(size) bytes")
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let quality = [kCGImageDestinationLossyCompressionQuality: 0.9] as [CFString: Any]
let progressive = quality.merging([kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: true]]) { a, _ in a }
let rotated = quality.merging([kCGImagePropertyOrientation: 6]) { a, _ in a }
writePicture(dir, "baseline-48mp.jpg", 8000, 6000, "public.jpeg", quality, noiseOnly: false)
writePicture(dir, "progressive-24mp.jpg", 6000, 4000, "public.jpeg", progressive, noiseOnly: false)
writePicture(dir, "noise-20mb.png", 2600, 2600, "public.png", [:], noiseOnly: true)
writePicture(dir, "uncompressed-24mp.tiff", 6000, 4000, "public.tiff", [:], noiseOnly: false)
writePicture(dir, "baseline-10mp.jpg", 3648, 2736, "public.jpeg", quality, noiseOnly: false)
writePicture(dir, "progressive-12mp.jpg", 4000, 3000, "public.jpeg", progressive, noiseOnly: false)
writePicture(dir, "progressive-16mp.jpg", 4608, 3456, "public.jpeg", progressive, noiseOnly: false)
writePicture(dir, "rotated-12mp.jpg", 4032, 3024, "public.jpeg", rotated, noiseOnly: false)
writeAnimation(dir, "animation-1920.gif", 1920, 2)
