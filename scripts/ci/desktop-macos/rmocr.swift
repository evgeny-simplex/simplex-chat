import AppKit
import Foundation
import Vision

let args = CommandLine.arguments
guard args.count > 1, let image = NSImage(contentsOf: URL(fileURLWithPath: args[1])),
      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
  FileHandle.standardError.write("usage: rmocr <png> [text to find]\n".data(using: .utf8)!)
  exit(2)
}
let find = args.count > 2 ? args[2] : nil
let width = Double(cgImage.width)
let height = Double(cgImage.height)

func box(_ rect: CGRect) -> String {
  "\(Int(rect.midX * width)) \(Int((1 - rect.midY) * height)) \(Int(rect.width * width)) \(Int(rect.height * height))"
}

let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.usesLanguageCorrection = false
try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
for observation in request.results ?? [] {
  guard let text = observation.topCandidates(1).first else { continue }
  print("LINE \(box(observation.boundingBox))\t\(text.string)")
  guard let find else { continue }
  var start = text.string.startIndex
  while let range = text.string.range(of: find, options: .caseInsensitive, range: start..<text.string.endIndex) {
    if let found = try? text.boundingBox(for: range) {
      print("FIND \(box(found.boundingBox))\t\(text.string)")
    }
    start = range.upperBound
  }
}
