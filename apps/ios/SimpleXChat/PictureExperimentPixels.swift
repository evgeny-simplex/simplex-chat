#if PICTURE_BENCH
import Foundation

let BENCH_ANIMATION_WIDTH = 480
let BENCH_ANIMATION_HEIGHT = 360
let ANIMATION_FRAMES = 50
let ANIMATION_DELAY_CENTISECONDS = 2

enum StillFormat: String {
    case jpeg
    case png
    case webp

    var quality: Int {
        switch self {
        case .jpeg: 90
        case .png: 100
        case .webp: 75
        }
    }
}

let PHOTO_SOURCES: [(name: String, format: StillFormat, width: Int, height: Int, seed: Int)] = [
    ("jpeg-1280x960", .jpeg, 1280, 960, 1),
    ("jpeg-4032x3024", .jpeg, 4032, 3024, 2),
    ("jpeg-8064x6048", .jpeg, 8064, 6048, 3),
    ("png-4032x3024", .png, 4032, 3024, 4),
    ("webp-1280x960", .webp, 1280, 960, 5),
    ("webp-4032x3024", .webp, 4032, 3024, 6),
    ("webp-1600x1200", .webp, 1600, 1200, 7),
]

final class PhotoPixels {
    private let width: Int
    private let octaves: [ColourOctave]
    private let salt: Int32
    private var sums: [Int]

    init(width: Int, height: Int, seed: Int) {
        let side = max(width, height)
        self.width = width
        octaves = [
            ColourOctave(width: width, cellSide: side / 5, amplitude: 110, step: 24, salt: Int32(seed * 8 + 1)),
            ColourOctave(width: width, cellSide: side / 40, amplitude: 48, step: 1, salt: Int32(seed * 8 + 2)),
            ColourOctave(width: width, cellSide: side / 160, amplitude: 36, step: 1, salt: Int32(seed * 8 + 3)),
            ColourOctave(width: width, cellSide: side / 500, amplitude: 28, step: 1, salt: Int32(seed * 8 + 4)),
        ]
        salt = Int32(seed * 8 + 5)
        sums = [Int](repeating: 0, count: width * 3)
    }

    func row(_ y: Int, _ pixels: inout [UInt32]) {
        for i in sums.indices { sums[i] = 128 }
        for octave in octaves { octave.add(y, &sums) }
        for x in 0..<width {
            let grain = pixelHash(Int32(x), Int32(y), salt)
            pixels[x] = 0xFF00_0000 | channel(x, 0, grain) << 16 | channel(x, 1, grain >> 8) << 8 | channel(x, 2, grain >> 16)
        }
    }

    private func channel(_ x: Int, _ c: Int, _ grain: Int32) -> UInt32 {
        UInt32(min(max(sums[x * 3 + c] + Int(grain & 15) - 8, 0), 255))
    }
}

final class ColourOctave {
    private let width: Int
    private let cell: Int
    private let amplitude: Int
    private let step: Int
    private let salt: Int32
    private var top: [Int]
    private var bottom: [Int]
    private var latticeRow = -1

    init(width: Int, cellSide: Int, amplitude: Int, step: Int, salt: Int32) {
        self.width = width
        cell = max(cellSide, 1)
        self.amplitude = amplitude
        self.step = step
        self.salt = salt
        top = [Int](repeating: 0, count: (width / cell + 2) * 3)
        bottom = top
    }

    func add(_ y: Int, _ sums: inout [Int]) {
        let gy = y / cell
        if gy != latticeRow {
            lattice(gy, &top)
            lattice(gy + 1, &bottom)
            latticeRow = gy
        }
        let fy = y % cell
        for x in 0..<width {
            let left = x / cell * 3
            let fx = x % cell
            for c in 0..<3 {
                let upper = top[left + c] * (cell - fx) + top[left + 3 + c] * fx
                let lower = bottom[left + c] * (cell - fx) + bottom[left + 3 + c] * fx
                let value = (upper * (cell - fy) + lower * fy) / (cell * cell)
                sums[x * 3 + c] += (value / step * step - 128) * amplitude / 128
            }
        }
    }

    private func lattice(_ gy: Int, _ values: inout [Int]) {
        for i in values.indices { values[i] = Int(pixelHash(Int32(i), Int32(gy), salt) & 0xFF) }
    }
}

final class ScreenshotPixels {
    private let width: Int
    private let height: Int
    private let alpha: Bool
    private let header: Int
    private let radius: Int
    private let pictureTop: Int
    private let pictureBottom: Int
    private let picture: PhotoPixels
    private var pictureRow: [UInt32]

    init(width: Int, height: Int, alpha: Bool) {
        self.width = width
        self.height = height
        self.alpha = alpha
        header = height / 16
        radius = width / 12
        pictureTop = height * 5 / 16
        pictureBottom = height * 9 / 16
        picture = PhotoPixels(width: width, height: height, seed: 11)
        pictureRow = [UInt32](repeating: 0, count: width)
    }

    func row(_ y: Int, _ pixels: inout [UInt32]) {
        if y >= pictureTop && y < pictureBottom { picture.row(y, &pictureRow) }
        for x in 0..<width { pixels[x] = alpha && outsideCorner(x, y) ? 0 : colour(x, y) }
    }

    private func colour(_ x: Int, _ y: Int) -> UInt32 {
        if y < header { return 0xFF2D_6CDF }
        if y >= pictureTop && y < pictureBottom && x >= width / 8 && x < width * 7 / 8 { return pictureRow[x] }
        return textLine(x, y - header)
    }

    private func textLine(_ x: Int, _ y: Int) -> UInt32 {
        let line = y / 48
        let inLine = y % 48
        let glyph = pixelHash(Int32((x - 120) / 14), Int32(line), 99)
        let glyphX = (x - 120) % 14
        let glyphWidth = 4 + Int(glyph & 7)
        let lineEnd = width - 120 - Int(pixelHash(Int32(line), 0, 5) & 511)
        let glyphTop = 12 + Int(unsignedShift(glyph, 3) & 7)
        if line % 4 == 0 && (x - 60) * (x - 60) + (inLine - 24) * (inLine - 24) < 28 * 28 {
            return 0xFF00_0000 | UInt32(line * 0x3A5F17 & 0xFF_FFFF)
        }
        if !(x >= 120 && x < lineEnd) || !(inLine >= glyphTop && inLine < 34) { return 0xFFFF_FFFF }
        if unsignedShift(glyph, 6) & 7 == 0 || glyphX >= glyphWidth { return 0xFFFF_FFFF }
        if glyphX == 0 || glyphX == glyphWidth - 1 { return 0xFF9A_9A9A }
        return 0xFF30_3030
    }

    private func outsideCorner(_ x: Int, _ y: Int) -> Bool {
        let dx = max(radius - x, x - (width - 1 - radius), 0)
        let dy = max(radius - y, y - (height - 1 - radius), 0)
        return dx * dx + dy * dy > radius * radius
    }
}

func benchPaletteRgb(_ index: Int) -> UInt32 {
    UInt32((index * 7) & 0xFF) << 16 | UInt32((255 - index) & 0xFF) << 8 | UInt32((index * 3) & 0xFF)
}

func benchFrameIndices(_ frame: Int) -> [UInt8] {
    let width = BENCH_ANIMATION_WIDTH
    return (0..<width * BENCH_ANIMATION_HEIGHT).map { (i: Int) -> UInt8 in
        let x = i % width
        let y = i / width
        let dx = x - frame * 12
        let dy = y - 180
        let circle: Int = dx * dx + dy * dy < 1600 ? 128 : 0
        let shade: Int = (x + frame * 8) / 24 + y / 24 + circle
        return UInt8(shade & 0xFF)
    }
}

func benchGif(frames: Int, delayCentiseconds: Int) -> Data {
    var out = Data()
    func short(_ v: Int) { out.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
    out.append(contentsOf: Array("GIF89a".utf8))
    short(BENCH_ANIMATION_WIDTH)
    short(BENCH_ANIMATION_HEIGHT)
    out.append(contentsOf: [0xF7, 0, 0])
    for i in 0..<256 {
        let rgb = benchPaletteRgb(i)
        out.append(contentsOf: [UInt8(rgb >> 16 & 0xFF), UInt8(rgb >> 8 & 0xFF), UInt8(rgb & 0xFF)])
    }
    out.append(contentsOf: [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0])
    for frame in 0..<frames {
        out.append(contentsOf: [0x21, 0xF9, 4, 0])
        short(delayCentiseconds)
        out.append(contentsOf: [0, 0, 0x2C])
        short(0)
        short(0)
        short(BENCH_ANIMATION_WIDTH)
        short(BENCH_ANIMATION_HEIGHT)
        out.append(contentsOf: [0, 8])
        let data = lzw(benchFrameIndices(frame))
        for start in stride(from: 0, to: data.count, by: 255) {
            let end = min(start + 255, data.count)
            out.append(UInt8(end - start))
            out.append(contentsOf: data[start..<end])
        }
        out.append(0)
    }
    out.append(0x3B)
    return out
}

private func lzw(_ pixels: [UInt8]) -> [UInt8] {
    let clear = 256
    let end = 257
    var out: [UInt8] = []
    var bits = 9
    var maxCode = 1 << bits
    var next = end + 1
    var buffer = 0
    var buffered = 0
    var codes: [Int: Int] = [:]
    func output(_ code: Int) {
        buffer |= code << buffered
        buffered += bits
        while buffered >= 8 {
            out.append(UInt8(buffer & 0xFF))
            buffer >>= 8
            buffered -= 8
        }
        if next >= maxCode && bits < 12 {
            bits += 1
            maxCode = 1 << bits
        }
    }
    output(clear)
    var prefix = Int(pixels[0])
    for i in 1..<pixels.count {
        let pixel = Int(pixels[i])
        let key = prefix << 8 | pixel
        if let code = codes[key] {
            prefix = code
        } else {
            output(prefix)
            prefix = pixel
            if next >= 4095 {
                output(clear)
                codes.removeAll(keepingCapacity: true)
                next = end + 1
                bits = 9
                maxCode = 1 << bits
            } else {
                codes[key] = next
                next += 1
            }
        }
    }
    output(prefix)
    output(end)
    if buffered > 0 { out.append(UInt8(buffer & 0xFF)) }
    return out
}

func pixelHash(_ x: Int32, _ y: Int32, _ salt: Int32) -> Int32 {
    var h = x &* -0x61C8_8647 &+ y &* 0x27D4_EB2D &+ salt
    h = (h ^ unsignedShift(h, 15)) &* 0x2C1B_3C6D
    return h ^ unsignedShift(h, 12)
}

func unsignedShift(_ value: Int32, _ bits: Int32) -> Int32 {
    Int32(bitPattern: UInt32(bitPattern: value) >> UInt32(bits))
}
#endif
