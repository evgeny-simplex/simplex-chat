
import ImageIO

final class PictureSpeedTests: XCTestCase {
    @MainActor
    func testSendAndShow() throws {
        let env = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: env["SPEED_OUT"] ?? NSTemporaryDirectory() + "speed.json")
        let rounds = Int(env["SPEED_ROUNDS"] ?? "") ?? 7
        let deadline = Date.now.addingTimeInterval(60)
        while !hasChatCtrl() && Date.now < deadline {
            RunLoop.main.run(until: Date.now.addingTimeInterval(0.2))
        }
        try XCTSkipUnless(hasChatCtrl(), "chat controller not initialized")
        try FileManager.default.createDirectory(at: getAppFilesDirectory(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: getTempFilesDirectory(), withIntermediateDirectories: true)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var results: [[String: Any]] = []
        for (name, file, make) in speedPictures() {
            let url = dir.appendingPathComponent(file)
            try autoreleasepool { try make().write(to: url) }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            for (operation, run) in speedOperations() {
                var times: [Double] = []
                var failure: String?
                let before = memoryFootprint().current
                let sampler = FootprintSampler()
                for round in 0..<(rounds + 2) {
                    let start = CACurrentMediaTime()
                    do {
                        try autoreleasepool { try run(url) }
                    } catch {
                        failure = "\(error)"
                        break
                    }
                    if round >= 2 { times.append((CACurrentMediaTime() - start) * 1000) }
                }
                let peak = sampler.stop()
                if let failure {
                    let result: [String: Any] = ["variant": env["SPEED_VARIANT"] ?? "", "picture": name, "bytes": bytes, "operation": operation, "failure": failure]
                    print("picture speed \(result)")
                    results.append(result)
                    continue
                }
                let sorted = times.sorted()
                let result: [String: Any] = [
                    "variant": env["SPEED_VARIANT"] ?? "",
                    "picture": name,
                    "bytes": bytes,
                    "operation": operation,
                    "medianMs": sorted[sorted.count / 2],
                    "minMs": sorted.first ?? 0,
                    "maxMs": sorted.last ?? 0,
                    "peakGrowthMB": megabytes(peak > before ? peak - before : 0)
                ]
                print("picture speed \(result)")
                results.append(result)
            }
        }
        try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]).write(to: out)
    }
}

private struct SpeedFailure: Error {
    let message: String
}

private func speedPictures() -> [(String, String, () throws -> Data)] {
    [
        ("photo, baseline JPEG, 4320 × 4320", "baseline.jpg", { try jpeg(memoryPhoto(1, CGSize(width: 4320, height: 4320), quality: 1), progressive: false) }),
        ("photo, progressive JPEG, 4032 × 3024", "progressive.jpg", { try jpeg(memoryPhoto(2, CGSize(width: 4032, height: 3024), quality: 1), progressive: true) }),
        ("screenshot, PNG, 5120 × 2880", "screenshot.png", { try png(screenshot(CGSize(width: 5120, height: 2880))) }),
        ("transparent, PNG, 2000 × 2000", "transparent.png", { try png(transparent(CGSize(width: 2000, height: 2000))) }),
        ("photo, JPEG, 1280 × 720", "small.jpg", { try jpeg(memoryPhoto(3, CGSize(width: 1280, height: 720), quality: 1), progressive: false) }),
        ("logo, PNG with alpha, 1630 × 466", "logo.png", { try png(transparent(CGSize(width: 1630, height: 466))) }),
        ("screenshot, PNG, 1200 × 600", "preview.png", { try png(screenshot(CGSize(width: 1200, height: 600))) }),
        ("received photo, JPEG, 1744 × 1308", "received.jpg", { memoryPhoto(4, CGSize(width: 1744, height: 1308), quality: 0.75) })
    ]
}

private func jpeg(_ source: Data, progressive: Bool) throws -> Data {
    guard let image = UIImage(data: source)?.cgImage else { throw SpeedFailure(message: "no image") }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { throw SpeedFailure(message: "no JPEG destination") }
    CGImageDestinationAddImage(destination, image, [
        kCGImageDestinationLossyCompressionQuality as String: 0.9,
        kCGImagePropertyJFIFDictionary as String: [kCGImagePropertyJFIFIsProgressive as String: progressive]
    ] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw SpeedFailure(message: "JPEG not written") }
    return data as Data
}

private func png(_ image: UIImage) throws -> Data {
    guard let data = image.pngData() else { throw SpeedFailure(message: "PNG not written") }
    return data
}

private func screenshot(_ size: CGSize) -> UIImage {
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
        UIColor.white.setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        for row in 0..<Int(size.height / 40) {
            UIColor(hue: CGFloat(row % 12) / 12, saturation: 0.3, brightness: 0.6, alpha: 1).setFill()
            ctx.fill(CGRect(x: 24, y: CGFloat(row) * 40 + 12, width: size.width * CGFloat(20 + row * 37 % 70) / 100, height: 16))
        }
    }
}

private func transparent(_ size: CGSize) -> UIImage {
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    format.opaque = false
    return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
        for i in 0..<40 {
            UIColor(hue: CGFloat(i) / 40, saturation: 0.8, brightness: 0.9, alpha: CGFloat(i % 5 + 1) / 5).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: size.width * CGFloat(i % 8) / 8, y: size.height * CGFloat(i / 8) / 5, width: size.width / 5, height: size.height / 4))
        }
    }
}

private func showWithUIImage(_ url: URL) throws {
    guard UIImage(data: try Data(contentsOf: url))?.preparingForDisplay() != nil else { throw SpeedFailure(message: "not decoded by UIImage") }
}
