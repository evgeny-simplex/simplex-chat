import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func hasAlpha(_ image: CGImage) -> Bool {
    guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return false }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
    var i = 0
    while i < image.width * image.height * 4 {
        if data[i] < 255 { return true }
        i += 4
    }
    return false
}

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for name in try FileManager.default.contentsOfDirectory(atPath: input.path).sorted() where name.hasSuffix(".png") {
    let options = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: "2000" as CFString,
    ] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(input.appendingPathComponent(name) as CFURL, nil),
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
        print("\(name): no thumbnail")
        continue
    }
    let alpha = hasAlpha(thumbnail)
    let base = (name as NSString).deletingPathExtension
    let url = output.appendingPathComponent(base + (alpha ? ".png" : ".jpg"))
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, (alpha ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else {
        print("\(name): no destination")
        continue
    }
    CGImageDestinationAddImage(destination, thumbnail, alpha ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    print("\(name): \(thumbnail.width) x \(thumbnail.height), alpha \(alpha), colour space \(thumbnail.colorSpace?.name.map { $0 as String } ?? "none"), written \(CGImageDestinationFinalize(destination))")
}
