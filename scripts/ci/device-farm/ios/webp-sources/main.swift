import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3, ["pixels", "animate"].contains(arguments[1]) else {
    FileHandle.standardError.write(Data("usage: webp-sources pixels|animate <directory>\n".utf8))
    exit(2)
}
let directory = URL(fileURLWithPath: arguments[2], isDirectory: true)

func writePixels(_ name: String, _ width: Int, _ height: Int, _ row: (Int, inout [UInt32]) -> Void) throws {
    var ppm = Data("P6\n\(width) \(height)\n255\n".utf8)
    ppm.reserveCapacity(ppm.count + width * height * 3)
    var line = [UInt32](repeating: 0, count: width)
    for y in 0..<height {
        row(y, &line)
        for argb in line { ppm.append(contentsOf: [UInt8(argb >> 16 & 0xFF), UInt8(argb >> 8 & 0xFF), UInt8(argb & 0xFF)]) }
    }
    try ppm.write(to: directory.appendingPathComponent("\(name).ppm"))
}

func littleEndian(_ value: Int, _ count: Int) -> [UInt8] {
    (0..<count).map { UInt8(value >> (8 * $0) & 0xFF) }
}

func riffChunk(_ id: String, _ body: Data) -> Data {
    var chunk = Data(id.utf8) + littleEndian(body.count, 4) + body
    if body.count % 2 == 1 { chunk.append(0) }
    return chunk
}

func webpImageChunks(_ webp: Data) -> Data {
    let bytes = [UInt8](webp)
    var out = Data()
    var offset = 12
    while offset + 8 <= bytes.count {
        let id = String(decoding: bytes[offset..<offset + 4], as: UTF8.self)
        let chunkBytes = 8 + (0..<4).reduce(0) { $0 | Int(bytes[offset + 4 + $1]) << (8 * $1) }
        let padded = chunkBytes + chunkBytes % 2
        if ["ALPH", "VP8 ", "VP8L"].contains(id) { out.append(contentsOf: bytes[offset..<min(offset + padded, bytes.count)]) }
        offset += padded
    }
    return out
}

func animatedWebpContainer(_ width: Int, _ height: Int, _ frames: [Data], _ durationMs: Int) -> Data {
    let alpha = frames.contains { $0.starts(with: Data("ALPH".utf8)) }
    var body = Data("WEBP".utf8)
    body += riffChunk("VP8X", Data([alpha ? 0x12 : 0x02, 0, 0, 0] + littleEndian(width - 1, 3) + littleEndian(height - 1, 3)))
    body += riffChunk("ANIM", Data(count: 6))
    for frame in frames {
        body += riffChunk("ANMF", Data(littleEndian(0, 3) + littleEndian(0, 3) + littleEndian(width - 1, 3) + littleEndian(height - 1, 3) + littleEndian(durationMs, 3) + [0x02]) + frame)
    }
    return riffChunk("RIFF", body)
}

func frameName(_ frame: Int) -> String {
    "webp-\(BENCH_ANIMATION_WIDTH)x\(BENCH_ANIMATION_HEIGHT)-frame-\(frame < 10 ? "0" : "")\(frame)"
}

if arguments[1] == "pixels" {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for source in PHOTO_SOURCES where source.format == .webp {
        let pixels = PhotoPixels(width: source.width, height: source.height, seed: source.seed)
        try writePixels(source.name, source.width, source.height, pixels.row)
    }
    for frame in 0..<ANIMATION_FRAMES {
        let indices = benchFrameIndices(frame)
        try writePixels(frameName(frame), BENCH_ANIMATION_WIDTH, BENCH_ANIMATION_HEIGHT) { y, line in
            for x in 0..<BENCH_ANIMATION_WIDTH { line[x] = 0xFF00_0000 | benchPaletteRgb(Int(indices[y * BENCH_ANIMATION_WIDTH + x])) }
        }
    }
} else {
    let frames = try (0..<ANIMATION_FRAMES).map { webpImageChunks(try Data(contentsOf: directory.appendingPathComponent("\(frameName($0)).webp"))) }
    let animation = animatedWebpContainer(BENCH_ANIMATION_WIDTH, BENCH_ANIMATION_HEIGHT, frames, ANIMATION_DELAY_CENTISECONDS * 10)
    try animation.write(to: directory.appendingPathComponent("webp-\(BENCH_ANIMATION_WIDTH)x\(BENCH_ANIMATION_HEIGHT).webp"))
}
