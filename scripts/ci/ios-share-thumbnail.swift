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
let name = input.lastPathComponent
let started = Date()
let options = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceShouldCacheImmediately: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: "2000" as CFString,
] as CFDictionary
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
    print("\(name): no thumbnail")
    exit(1)
}
let thumbnailed = Date()
let alpha = hasAlpha(thumbnail)
let url = output.appendingPathComponent(input.deletingPathExtension().lastPathComponent + (alpha ? ".png" : ".jpg"))
guard let destination = CGImageDestinationCreateWithURL(url as CFURL, (alpha ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else {
    print("\(name): no destination")
    exit(1)
}
CGImageDestinationAddImage(destination, thumbnail, alpha ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
let written = CGImageDestinationFinalize(destination)
let ms = { (from: Date, to: Date) in Int(to.timeIntervalSince(from) * 1000) }
print("\(name): \(thumbnail.width) x \(thumbnail.height), alpha \(alpha), thumbnail \(ms(started, thumbnailed)) ms, encoded \(ms(thumbnailed, Date())) ms, written \(written)")
