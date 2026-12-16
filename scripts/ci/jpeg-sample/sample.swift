import CoreGraphics
import Foundation
import ImageIO

func photo(_ seed: Int, _ width: Int, _ height: Int) -> CGImage {
    var state = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
    func random() -> CGFloat {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
    }
    let space = CGColorSpace(name: CGColorSpace.displayP3)!
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
    ctx.setFillColor(CGColor(colorSpace: space, components: [random(), random(), random(), 1])!)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for _ in 0..<500 {
        ctx.setFillColor(CGColor(colorSpace: space, components: [random(), random(), random(), 0.7])!)
        let side = CGFloat(width) * random() / 6
        ctx.fillEllipse(in: CGRect(x: CGFloat(width) * random() - side / 2, y: CGFloat(height) * random() - side / 2, width: side, height: side))
    }
    return ctx.makeImage()!
}

func jpeg(_ image: CGImage, quality: CGFloat, progressive: Bool?) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    var properties: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: quality]
    if let progressive {
        properties[kCGImagePropertyJFIFDictionary as String] = [kCGImagePropertyJFIFIsProgressive as String: progressive]
    }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let image = photo(1, 4320, 4320)
let source = jpeg(image, quality: 1, progressive: nil)
let decoded = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(source as CFData, nil)!, 0, nil)!
try jpeg(decoded, quality: 0.9, progressive: false).write(to: out.appendingPathComponent("baseline-4320.jpg"))
try jpeg(photo(4, 1744, 1308), quality: 0.75, progressive: nil).write(to: out.appendingPathComponent("received-1744.jpg"))
