#if PICTURE_BENCH
import CryptoKit
import ImageIO
import Network
import SimpleXChat
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private let EXPERIMENT_SOURCES_DIR = "picture-experiment-sources-2"
private let BUNDLED_SOURCES_DIR = "PictureExperimentSources"
private let EXPERIMENT_PREVIEW_MAX_SIZE: Int64 = 14000
private let SIDE_NANOS: Int64 = 60_000_000_000
private let PRECISION = 0.05
private let CONFIDENCE_Z = 1.96
private let THERMAL_WAIT_NANOS: Int64 = 120_000_000_000
private let EXCLUDED_CPU = 1
private let EXCLUDED_FAILED = 2
private let ROW_ALIGNMENT = 64
private let SWIFTY_GIF_MEMORY_LIMIT_MB = 50
private let PREPARE_OPTIONS = #"{"picked":true,"square":false,"picture":{"maxSize":261120,"format":"auto"},"previewMaxSize":14000}"#

@main
struct PictureBenchMain {
    @MainActor
    static func main() {
        if launchArgument("out") != nil {
            PictureExperimentApp.main()
        } else {
            SimpleXApp.main()
        }
    }
}

struct PictureExperimentApp: App {
    init() {
        DispatchQueue.global(qos: .background).sync {
            haskell_init()
        }
    }

    var body: some Scene {
        WindowGroup {
            Text(verbatim: "Picture experiment")
                .onAppear(perform: startExperiment)
        }
    }
}

private var experimentStarted = false

@MainActor
private func startExperiment() {
    guard !experimentStarted else { return }
    experimentStarted = true
    UIApplication.shared.isIdleTimerDisabled = true
    UIDevice.current.isBatteryMonitoringEnabled = true
    let maximumFramesPerSecond = UIScreen.main.maximumFramesPerSecond
    let thread = Thread {
        let stream = ExperimentStream(port: launchArgument("stream").flatMap { UInt16($0) })
        do {
            if let parameters = try ExperimentParameters.parse(launchArgument) {
                try PictureExperiment(parameters, maximumFramesPerSecond: maximumFramesPerSecond, stream: stream.send).run()
            }
        } catch {
            stream.send(["EXPERIMENT DEVICE\taborted\t\(error)"])
        }
        stream.close()
    }
    thread.name = "experiment"
    thread.stackSize = 16 << 20
    thread.start()
}

private func appDirectory(_ directory: FileManager.SearchPathDirectory) -> URL {
    FileManager.default.urls(for: directory, in: .userDomainMask)[0]
}

private func launchArgument(_ name: String) -> String? {
    let arguments = ProcessInfo.processInfo.arguments
    guard let i = arguments.firstIndex(of: "-experiment-\(name)"), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}

struct ExperimentError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

enum ExperimentSide: String, CaseIterable {
    case master = "master"
    case sandboxNew = "sandbox-new"
    case sandboxReset = "sandbox-reset"
    case sandboxReuse = "sandbox-reuse"

    var sandboxInstances: Int32? {
        switch self {
        case .master: nil
        case .sandboxNew: 0
        case .sandboxReset: 1
        case .sandboxReuse: 2
        }
    }
}

enum ExperimentOperation: String, CaseIterable {
    case send
    case row
    case full
    case preview
    case anim

    var shows: Bool { self != .send }

    var sides: [ExperimentSide] {
        switch self {
        case .send, .anim: [.master, .sandboxNew]
        case .row, .full, .preview: ExperimentSide.allCases
        }
    }

    var sources: [String] {
        switch self {
        case .send: ["jpeg-1280x960", "jpeg-4032x3024", "jpeg-8064x6048", "png-1179x2556", "png-4032x3024", "webp-1280x960", "webp-4032x3024"]
        case .row, .full: ["jpeg-sent", "png-sent", "webp-1600x1200", "jpeg-4032x3024"]
        case .preview: ["jpeg-preview", "png-preview"]
        case .anim: ["gif-480x360", "webp-480x360"]
        }
    }

    var blockNanos: Int64 { shows ? 3_000_000_000 : 5_000_000_000 }
    var minOperations: Int { shows ? 30 : 10 }
    var maxOperations: Int { shows ? 60 : 20 }
}

enum ExperimentCondition: String, CaseIterable {
    case main
    case background
    case little
    case big
}

struct ExperimentSource {
    let name: String
    let format: String
    let width: Int
    let height: Int
    let frames: Int
    let file: URL
    let input: String
}

enum ExperimentOutcome {
    case shown(width: Int, height: Int, bytes: Int)
    case sent(picture: Data, preview: String)
    case failed(String)
}

struct ThermalState {
    let status: Int
}

struct MemoryMeasurement {
    let operation: ExperimentOperation
    let source: String
    let side: ExperimentSide
}

struct ExperimentParameters {
    let operations: [ExperimentOperation]
    let conditions: [ExperimentCondition]
    let seed: Int64
    let repeatFraction: Double
    let memory: MemoryMeasurement?
    let out: URL

    static func parse(_ argument: (String) -> String?) throws -> ExperimentParameters? {
        func value(_ name: String) -> String? {
            argument(name).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let out = value("out") else { return nil }
        let repeatFraction = try value("repeat").map { try number($0) { Double($0) } } ?? 0.05
        guard (0...1).contains(repeatFraction) else { throw ExperimentError("repeat \(repeatFraction) is outside 0..1") }
        return ExperimentParameters(
            operations: try value("operations")?.components(separatedBy: ",").map { try named($0, ExperimentOperation.self) } ?? ExperimentOperation.allCases,
            conditions: try value("conditions")?.components(separatedBy: ",").map { try named($0, ExperimentCondition.self) } ?? ExperimentCondition.allCases,
            seed: try value("seed").map { try number($0) { Int64($0) } } ?? 0,
            repeatFraction: repeatFraction,
            memory: try value("memory").map(memoryMeasurement),
            out: out.hasPrefix("/") ? URL(fileURLWithPath: out) : appDirectory(.documentDirectory).appendingPathComponent(out)
        )
    }

    private static func memoryMeasurement(_ value: String) throws -> MemoryMeasurement {
        let parts = value.components(separatedBy: "/")
        guard parts.count == 3 else { throw ExperimentError("memory \(value) is not operation/source/side") }
        let operation = try named(parts[0], ExperimentOperation.self)
        guard operation.sources.contains(parts[1]) else { throw ExperimentError("\(parts[1]) is not a source of \(operation.rawValue)") }
        let side = try named(parts[2], ExperimentSide.self)
        guard operation.sides.contains(side) else { throw ExperimentError("\(side.rawValue) is not a side of \(operation.rawValue)") }
        return MemoryMeasurement(operation: operation, source: parts[1], side: side)
    }

    private static func named<T: RawRepresentable & CaseIterable>(_ name: String, _ type: T.Type) throws -> T where T.RawValue == String {
        guard let value = T(rawValue: name.trimmingCharacters(in: .whitespaces)) else {
            throw ExperimentError("unknown \(name), expected one of \(T.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        return value
    }

    private static func number<T>(_ text: String, _ parse: (String) -> T?) throws -> T {
        guard let value = parse(text) else { throw ExperimentError("\(text) is not a number") }
        return value
    }
}

final class PictureExperiment {
    private let parameters: ExperimentParameters
    private let device = machine()
    private let maximumFramesPerSecond: Int
    private let results: ExperimentResults
    private let sources: ExperimentSources
    private var threads: [ExperimentCondition: ExperimentThread] = [:]
    private var placements: [(condition: ExperimentCondition, placement: ConditionPlacement)] = []
    private var outputs = Set<String>()
    private var failures = Set<String>()
    private var startThermal: ThermalState?

    init(_ parameters: ExperimentParameters, maximumFramesPerSecond: Int, stream: @escaping ([String]) -> Void) throws {
        self.parameters = parameters
        self.maximumFramesPerSecond = maximumFramesPerSecond
        results = try ExperimentResults(parameters.out, stream: stream)
        sources = ExperimentSources(appDirectory(.cachesDirectory).appendingPathComponent(EXPERIMENT_SOURCES_DIR, isDirectory: true))
    }

    func run() {
        defer {
            results.close()
            threads.values.forEach { $0.close() }
        }
        do {
            chat_bench_configure(1, 0)
            let memory = parameters.memory
            resolvePlacements(memory == nil ? parameters.conditions : [.background])
            writeDevice()
            if let memory {
                try measureMemory(memory)
            } else {
                try runGroups()
            }
        } catch {
            results.line("DEVICE", "aborted", "\(error)")
        }
    }

    private func resolvePlacements(_ conditions: [ExperimentCondition]) {
        for condition in conditions {
            let placement: ConditionPlacement = switch condition {
            case .main: .mainThread
            case .background: .dedicated(cpuMask: 0, qos: 0)
            case .little: .dedicated(cpuMask: 0, qos: Int32(QOS_CLASS_BACKGROUND.rawValue))
            case .big: .dedicated(cpuMask: 0, qos: Int32(QOS_CLASS_USER_INTERACTIVE.rawValue))
            }
            if case let .dedicated(cpuMask, qos) = placement {
                let status = thread(condition).call { chat_bench_set_thread(cpuMask, qos) }
                placements.append((condition, status == 0 ? placement : .unavailable("chat_bench_set_thread returned \(status)")))
            } else {
                placements.append((condition, placement))
            }
        }
    }

    private func placement(_ condition: ExperimentCondition) -> ConditionPlacement {
        placements.first { $0.condition == condition }?.placement ?? .unavailable("not resolved")
    }

    private func thread(_ condition: ExperimentCondition) -> ExperimentThread {
        if let thread = threads[condition] { return thread }
        let thread: ExperimentThread = condition == .main ? MainExperimentThread() : DedicatedExperimentThread("experiment-\(condition.rawValue)")
        threads[condition] = thread
        return thread
    }

    private func writeDevice() {
        deviceLines().forEach { results.line("DEVICE", $0.0, $0.1) }
        results.line("DEVICE", "clock", "clock_gettime_nsec_np(CLOCK_MONOTONIC), which counts sleep as CLOCK_BOOTTIME does")
        results.line("DEVICE", "operations", parameters.operations.map(\.rawValue).joined(separator: ","))
        results.line("DEVICE", "conditions", parameters.conditions.map(\.rawValue).joined(separator: ","))
        results.line("DEVICE", "seed", parameters.seed)
        results.line("DEVICE", "repeat", parameters.repeatFraction)
        results.line("DEVICE", "memory", parameters.memory.map { "\($0.operation.rawValue)/\($0.source)/\($0.side.rawValue)" })
        results.line("DEVICE", "available_processors", ProcessInfo.processInfo.activeProcessorCount)
        for (condition, placement) in placements {
            results.line("DEVICE", "condition_\(condition.rawValue)", placement.description)
            if case .unavailable = placement { continue }
            results.line("DEVICE", "thread_\(condition.rawValue)", thread(condition).call(threadScheduling))
        }
        startThermal = thermal()
        results.line("DEVICE", "thermal_status_start", startThermal?.status)
        results.line("DEVICE", "thermal_headroom_start", "")
        results.line("DEVICE", "sandbox_placement", "chat_bench_configure 1: the worker takes the caller's QoS, as the host does on Apple platforms in every mode")
        results.line("DEVICE", "excluded", "\(EXCLUDED_CPU): ran on a CPU outside the condition's mask, \(EXCLUDED_FAILED): the operation failed")
        results.line("DEVICE", "warm_up", "the first block of each side is written as its BLOCK line only")
        results.line("DEVICE", "instance_ns", "ns creating and freeing sandbox instances, from chat_bench_sandbox_totals")
        results.line("DEVICE", "cpu", "the CPU number of pthread_cpu_number_np after the operation, by chat_bench_current_cpu; empty when it returns -1")
        results.line("DEVICE", "block_energy_nj", "the 7th field of BLOCK: the process's energy over the block from proc_pid_rusage, by chat_bench_energy_nj; empty when it returns -1")
        results.flush()
    }

    private func deviceLines() -> [(String, String)] {
        let (model, os, battery) = DispatchQueue.main.sync { () -> (String, String, String) in
            let device = UIDevice.current
            return (device.model, "\(device.systemName) \(device.systemVersion)", "level \(device.batteryLevel), state \(device.batteryState.rawValue)")
        }
        let bundle = Bundle.main.infoDictionary ?? [:]
        let manifest = (Bundle.main.url(forResource: "manifest", withExtension: "txt", subdirectory: BUNDLED_SOURCES_DIR)).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        return [
            ("model", "\(device) \(model)"),
            ("os", os),
            ("build", sysctlText("kern.osversion")),
            ("app", "\(Bundle.main.bundleIdentifier ?? "") \(bundle["CFBundleShortVersionString"] ?? "") (\(bundle["CFBundleVersion"] ?? ""))"),
            ("apple_performance_levels", ["hw.nperflevels", "hw.perflevel0.logicalcpu", "hw.perflevel1.logicalcpu"].map { "\($0)=\(sysctlNumber($0))" }.joined(separator: ",")),
            ("low_power_mode", "\(ProcessInfo.processInfo.isLowPowerModeEnabled)"),
            ("battery", battery),
            ("screen_max_fps", "\(maximumFramesPerSecond)"),
            ("address_space_end", addressSpaceEnd()),
            ("energy_nj_start", "\(chat_bench_energy_nj())"),
            ("process", "the app built with PICTURE_BENCH, launched with the experiment's arguments by the UI test PictureExperimentUITests; hs_init as the app does, the chat not started"),
            ("main_thread", "the app's main thread, by DispatchQueue.main.sync for each operation"),
            ("master_send", "chat_bench_master_resize_image_file_uri(path, 14000), then chat_bench_master_resize_image_file(path, 261120, -1) decoded from base64, as master's imagePreview and saveImageFile; " +
                "for an output either returns empty, as for WebP: UIImage(data:) of the file, made once for both outputs, then imageHasAlpha, jpegData(0.85) or pngData, " +
                "and chat_bench_master_resize_image_uri or chat_bench_master_resize_image, as master's resizeImageToStrSize and saveImage; " +
                "without the reads, UIImage(data:) and the file copy of master's loadImageFileFromURL at the pick, and without the file write"),
            ("master_row", "the file read, isImageFile, UIImage(data:) and SwiftyGif's setGifFromData, then UIImage(data:) again, as master's getLoadedImage; " +
                "the decode, which master defers to drawing, forced by drawing the CGImage into a bitmap context of its size"),
            ("master_full", "as master_row, as master shows the same full-size picture in the chat and in full screen"),
            ("master_preview", "Data(base64Encoded:) and UIImage(data:) of master's imageFromBase64 without its cache, the decode forced as in master_row"),
            ("master_anim", "GIF: master's getLoadedImage, then the ImageIO calls of SwiftyGif 5e86193: setGifFromData at levelOfIntegrity 1, the first frame of setGifImage, " +
                "and CGImageSourceCreateImageAtIndex for each entry of its display order, all before the first is shown when they fit the 50 MB of prepareCache, " +
                "else each before it is shown; the first frame and each entry drawn into one bitmap context of the frame's size, without the waits between frames; " +
                "animated WebP: its first frame only, as master shows it, the decode forced as in master_row"),
            ("sandbox_show", "chat_image_open in a box of master's size, chat_image_next_frame as BGRA into a buffer of the size it reports, with rows aligned to \(ROW_ALIGNMENT) bytes, chat_image_close"),
            ("sandbox_send", "chat_prepare_image(path, -1, picked, the picture within 261120 bytes as auto, the preview within 14000), the JSON and the picture's base64 decoded"),
            ("sources", "JPEG at quality 0.9 and PNG encoded by ImageIO at the start; GIF by the runner's own encoder; WebP bundled in the app"),
            ("sources_webp", manifest?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "no manifest"),
        ]
    }

    private func runGroups() throws {
        let groups = try buildGroups()
        try writeSources()
        let random = KotlinRandom(seed: parameters.seed)
        let first = random.shuffled(Array(groups.indices))
        let again = Array(random.shuffled(first).prefix(Int(ceil(Double(groups.count) * parameters.repeatFraction))))
        for (order, index) in first.enumerated() { try runGroup(groups[index], index, order, 1) }
        for (k, index) in again.enumerated() { try runGroup(groups[index], groups.count + k, first.count + k, 2) }
        results.line("DEVICE", "sandbox_instances_created", sandboxTotals()[0])
        results.line("END", first.count + again.count, results.samples, results.excluded)
    }

    private func buildGroups() throws -> [ExperimentGroup] {
        var masterAbsent: [String] = []
        var firstFrameOnly: [String] = []
        let conditions = parameters.conditions.filter { placement($0).available }
        var groups: [ExperimentGroup] = []
        for operation in parameters.operations {
            for name in operation.sources {
                let source = try sources.source(name)
                let sides = operation.sides.compactMap { side in sideWork(side, operation, source).map { GroupSide(side: side, work: $0) } }
                if !sides.contains(where: { $0.side == .master }) { masterAbsent.append("\(operation.rawValue)/\(name)") }
                if operation == .anim && source.format == StillFormat.webp.rawValue { firstFrameOnly.append("\(operation.rawValue)/\(name)") }
                groups += conditions.filter { operation.shows || $0 != .main }.map { ExperimentGroup(operation: operation, source: source, condition: $0, sides: sides) }
            }
        }
        results.line("DEVICE", "master_absent", masterAbsent.joined(separator: ","))
        results.line("DEVICE", "master_first_frame_only", firstFrameOnly.joined(separator: ","))
        return groups
    }

    private func writeSources() throws {
        for source in sources.made {
            let size = try fileSize(source.file)
            let digest = try sha256(source.file)
            results.line("SOURCE", source.name, source.format, source.width, source.height, size, digest)
        }
        results.line("DEVICE", "sources_generated", sources.generated.joined(separator: ","))
        results.line("DEVICE", "sources_bundled", sources.bundled.joined(separator: ","))
        results.flush()
    }

    private func sideWork(_ side: ExperimentSide, _ operation: ExperimentOperation, _ source: ExperimentSource) -> (() throws -> ExperimentOutcome)? {
        if side == .master { return masterSide(operation, source) }
        let box = masterSize(source)
        switch operation {
        case .send: return sandboxSend(source.file.path)
        case .row, .full: return sandboxShow(source.input, origin: 0, box: box, animation: false)
        case .preview: return sandboxShow(source.input, origin: 2, box: box, animation: false)
        case .anim: return sandboxShow(source.input, origin: 0, box: box, animation: true)
        }
    }

    private func masterSize(_ source: ExperimentSource) -> (width: Int, height: Int) {
        (source.width, source.height)
    }

    private func masterSide(_ operation: ExperimentOperation, _ source: ExperimentSource) -> (() throws -> ExperimentOutcome)? {
        let maximumFramesPerSecond = maximumFramesPerSecond
        switch operation {
        case .send: return { masterSendPicked(source.file) }
        case .row, .full: return { try masterLoadedImage(source.file, maximumFramesPerSecond).map { masterShown($0.image) } ?? .failed("getLoadedImage returned no picture") }
        case .preview: return { masterPreviewImage(source.input).map(masterShown) ?? .failed("imageFromBase64 returned no picture") }
        case .anim: return { try masterPlayedAnimation(source, maximumFramesPerSecond) }
        }
    }

    private func sandboxSend(_ path: String) -> () throws -> ExperimentOutcome {
        {
            var cPath = path.cString(using: .utf8)!
            var cOptions = PREPARE_OPTIONS.cString(using: .utf8)!
            guard let json = chat_prepare_image(&cPath, -1, &cOptions).flatMap(dataFromCString) else { return .failed("chat_prepare_image returned an empty string") }
            let prepared = try jsonDecoder.decode(PreparedPicture.self, from: json)
            switch prepared {
            case let .prepared(picture, preview):
                guard let picture else { return .failed("prepared without a picture") }
                guard let bytes = Data(base64Encoded: picture) else { return .failed("the picture is not base64") }
                return .sent(picture: bytes, preview: preview)
            case let .refused(refusal): return .failed("refused: \(refusal)")
            case let .transient(failure): return .failed("transient: \(failure)")
            default: return .failed("prepared as \(prepared)")
            }
        }
    }

    private func sandboxShow(_ input: String, origin: Int32, box: (width: Int, height: Int), animation: Bool) -> () throws -> ExperimentOutcome {
        {
            var info = chat_image_info()
            var cSource = input.cString(using: .utf8)!
            let image = chat_image_open(&cSource, nil, nil, origin, Int32(box.width), Int32(box.height), &info)
            let status = info.status
            guard status == 0 || status == 3 || status == 4, let image else { return .failed("opened with status \(status)") }
            defer { chat_image_close(image) }
            if animation && status != 4 { return .failed("opened with status \(status), not as an animation") }
            return sandboxFrames(image, info, frames: animation ? Int(info.frame_count) : 1)
        }
    }

    private func runGroup(_ group: ExperimentGroup, _ id: Int, _ order: Int, _ run: Int) throws {
        let thermal = awaitThermal()
        results.line("GROUP", id, group.operation.rawValue, group.source.name, group.condition.rawValue, order, thermal?.status, "")
        results.flush()
        let states = KotlinRandom(seed: parameters.seed + Int64(id)).shuffled(group.sides).map(SideState.init)
        var forward = true
        while states.contains(where: { !$0.done }) {
            for state in forward ? states : Array(states.reversed()) where !state.done {
                try runBlock(group, id, run, state)
            }
            forward.toggle()
        }
    }

    private func thermal() -> ThermalState {
        ThermalState(status: ProcessInfo.processInfo.thermalState.rawValue)
    }

    private func awaitThermal() -> ThermalState? {
        guard startThermal != nil else { return nil }
        let deadline = experimentNanos() + THERMAL_WAIT_NANOS
        while true {
            let now = thermal()
            if now.status == 0 || experimentNanos() >= deadline { return now }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private func runBlock(_ group: ExperimentGroup, _ id: Int, _ run: Int, _ state: SideState) throws {
        let thread = self.thread(group.condition)
        let placement = self.placement(group.condition)
        if case let .dedicated(cpuMask, qos) = placement {
            let status = thread.call { chat_bench_set_thread(cpuMask, qos) }
            guard status == 0 else { throw ExperimentError("chat_bench_set_thread returned \(status) for \(group.condition.rawValue)") }
        }
        if let instances = state.side.side.sandboxInstances { chat_bench_configure(1, instances) }
        let warmUp = state.blocks == 0
        let energyStart = chat_bench_energy_nj()
        let start = experimentNanos()
        var operations = 0
        while true {
            let work = state.side.work
            let measured = thread.call { measure(work) }
            operations += 1
            let elapsed = experimentNanos() - start
            if !warmUp {
                let excluded = exclusion(measured, placement)
                writeSample(group, id, run, state, measured, excluded)
                state.attempts += 1
                if excluded == 0 { state.include(measured.wallNanos) }
                if state.stops(group.operation, elapsed) {
                    state.done = true
                    break
                }
            }
            if elapsed >= group.operation.blockNanos { break }
        }
        let end = experimentNanos()
        let energyEnd = chat_bench_energy_nj()
        if !warmUp { state.measuredNanos += end - start }
        results.line("BLOCK", id, state.side.side.rawValue, state.blocks, start, end, operations, energyStart >= 0 && energyEnd >= 0 ? energyEnd - energyStart : nil)
        state.blocks += 1
        results.flush()
    }

    private func exclusion(_ measured: Measured, _ placement: ConditionPlacement) -> Int {
        if case .failed = measured.outcome { return EXCLUDED_FAILED }
        if case let .dedicated(cpuMask, _) = placement, cpuMask != 0, !(placement.allows(measured.firstCpu) && placement.allows(measured.lastCpu)) { return EXCLUDED_CPU }
        return 0
    }

    private func writeSample(_ group: ExperimentGroup, _ id: Int, _ run: Int, _ state: SideState, _ measured: Measured, _ excluded: Int) {
        let side = state.side.side
        let output: (width: Int?, height: Int?, bytes: Int?)
        switch measured.outcome {
        case let .shown(width, height, bytes):
            output = (width, height, bytes)
        case let .sent(picture, preview):
            writeOutputs(group, side, picture, preview)
            let size = stillSize([UInt8](picture))
            output = (size?.width, size?.height, picture.count)
        case let .failed(reason):
            let key = "failure:\(group.operation.rawValue):\(group.source.name):\(side.rawValue):\(group.condition.rawValue)"
            if failures.insert(key).inserted { results.line("DEVICE", key, reason) }
            output = (nil, nil, nil)
        }
        results.line(
            "SAMPLE", device, run, id, group.operation.rawValue, group.source.name, group.condition.rawValue, side.rawValue, state.blocks, state.attempts, excluded,
            measured.wallNanos, measured.threadCpuNanos, measured.processCpuNanos, measured.workerCpuNanos, measured.instanceNanos, measured.lastCpu >= 0 ? measured.lastCpu : nil, "",
            output.width, output.height, output.bytes, measured.startedNanos
        )
        results.counted(excluded != 0)
    }

    private func writeOutputs(_ group: ExperimentGroup, _ side: ExperimentSide, _ picture: Data, _ preview: String) {
        let key = "output:\(group.operation.rawValue):\(group.source.name):\(side.rawValue)"
        guard outputs.insert(key).inserted else { return }
        let pictureBytes = [UInt8](picture)
        let pictureSize = stillSize(pictureBytes)
        results.line("SOURCE", "\(key):picture", stillFormat(pictureBytes), pictureSize?.width, pictureSize?.height, picture.count, sha256(picture))
        let previewBytes = dataUriBytes(preview).map { [UInt8]($0) } ?? []
        let previewSize = stillSize(previewBytes)
        results.line("SOURCE", "\(key):preview", stillFormat(previewBytes), previewSize?.width, previewSize?.height, preview.count, sha256(Data(preview.utf8)))
    }

    private func measureMemory(_ memory: MemoryMeasurement) throws {
        let source = try sources.source(memory.source)
        try writeSources()
        guard let work = sideWork(memory.side, memory.operation, source) else { throw ExperimentError("\(memory.operation.rawValue)/\(memory.source) has no \(memory.side.rawValue) side here") }
        guard case .dedicated = placement(.background) else { throw ExperimentError("the background condition is \(placement(.background).description)") }
        let thread = self.thread(.background)
        if let instances = memory.side.sandboxInstances { chat_bench_configure(1, instances) }
        results.line("DEVICE", "memory_reset", chat_bench_reset_peak_memory())
        results.line("DEVICE", "memory_after_reset_bytes", chat_bench_peak_memory())
        let outcome = thread.call { autoreleasepool { Result(catching: work) } }
        let peak = chat_bench_peak_memory()
        switch outcome {
        case let .success(.failed(reason)): results.line("DEVICE", "failure:\(memory.operation.rawValue):\(memory.source):\(memory.side.rawValue):background", reason)
        case let .failure(error): results.line("DEVICE", "failure:\(memory.operation.rawValue):\(memory.source):\(memory.side.rawValue):background", "\(error)")
        case .success: break
        }
        results.line("MEMORY", memory.operation.rawValue, memory.source, memory.side.rawValue, peak)
        results.line("END", 0, 0, 0)
    }
}

private func measure(_ work: () throws -> ExperimentOutcome) -> Measured {
    let totals = sandboxTotals()
    let processCpu = chat_bench_process_cpu_ns()
    let threadCpu = chat_bench_thread_cpu_ns()
    let firstCpu = chat_bench_current_cpu()
    let started = experimentNanos()
    let outcome = autoreleasepool { () -> ExperimentOutcome in
        do {
            return try work()
        } catch {
            return .failed("\(error)")
        }
    }
    let ended = experimentNanos()
    let lastCpu = chat_bench_current_cpu()
    let threadCpuEnd = chat_bench_thread_cpu_ns()
    let processCpuEnd = chat_bench_process_cpu_ns()
    let totalsEnd = sandboxTotals()
    return Measured(
        outcome: outcome,
        startedNanos: started,
        wallNanos: ended - started,
        threadCpuNanos: threadCpuEnd - threadCpu,
        processCpuNanos: processCpuEnd - processCpu,
        workerCpuNanos: totalsEnd[3] - totals[3],
        instanceNanos: totalsEnd[1] - totals[1] + totalsEnd[2] - totals[2],
        firstCpu: firstCpu,
        lastCpu: lastCpu
    )
}

private func sandboxTotals() -> [Int64] {
    var totals = [Int64](repeating: 0, count: 4)
    totals.withUnsafeMutableBufferPointer { chat_bench_sandbox_totals($0.baseAddress) }
    return totals
}

private func sandboxFrames(_ image: UnsafeMutableRawPointer, _ info: chat_image_info, frames: Int) -> ExperimentOutcome {
    let width = Int(info.width)
    let height = Int(info.height)
    let rowBytes = alignedRowBytes(width)
    let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: rowBytes * height)
    defer { pixels.deallocate() }
    for _ in 0..<frames {
        let status = chat_image_next_frame(image, pixels, Int32(rowBytes), Int32(height), 1)
        if status < 0 { return .failed("chat_image_next_frame returned \(status)") }
    }
    return .shown(width: width, height: height, bytes: width * height * 4 * frames)
}

private func alignedRowBytes(_ width: Int) -> Int {
    (width * 4 + ROW_ALIGNMENT - 1) / ROW_ALIGNMENT * ROW_ALIGNMENT
}

private func experimentNanos() -> Int64 {
    Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC))
}

private func masterSendPicked(_ url: URL) -> ExperimentOutcome {
    var picked: UIImage??
    let image = { () -> UIImage? in
        if let picked { return picked }
        let loaded = (try? Data(contentsOf: url)).flatMap { UIImage(data: $0) }
        picked = .some(loaded)
        return loaded
    }
    let preview = masterResizeImageFileToStrSize(url, maxDataSize: EXPERIMENT_PREVIEW_MAX_SIZE) ?? image().flatMap { masterResizeImageToStrSizeSync($0, maxDataSize: EXPERIMENT_PREVIEW_MAX_SIZE) }
    let picture = masterSaveImageFile(url) ?? image().flatMap(masterSaveImage)
    guard let preview else { return .failed("master's pipeline made no preview") }
    guard let picture else { return .failed("master's pipeline made no picture") }
    return .sent(picture: picture, preview: preview)
}

private enum MasterLoadedImage {
    case still(UIImage)
    case gif(UIImage, SwiftyGifTimeline)

    var image: UIImage {
        switch self {
        case let .still(image): image
        case let .gif(image, _): image
        }
    }
}

private func masterLoadedImage(_ url: URL, _ maximumFramesPerSecond: Int) throws -> MasterLoadedImage? {
    let data = try Data(contentsOf: url)
    guard isMasterImageFile(data) else { return nil }
    guard let img = UIImage(data: data) else { return nil }
    do {
        return try SwiftyGifTimeline.parse(data, maximumFramesPerSecond).map { MasterLoadedImage.gif(img, $0) } ?? .still(img)
    } catch {
        return UIImage(data: data).map(MasterLoadedImage.still)
    }
}

private func masterPreviewImage(_ base64Encoded: String) -> UIImage? {
    if let data = Data(base64Encoded: masterDropImagePrefix(base64Encoded)), let img = UIImage(data: data) {
        return img
    }
    return nil
}

private func masterPlayedAnimation(_ source: ExperimentSource, _ maximumFramesPerSecond: Int) throws -> ExperimentOutcome {
    guard let loaded = try masterLoadedImage(source.file, maximumFramesPerSecond) else { return .failed("getLoadedImage returned no picture") }
    guard case let .gif(_, gif) = loaded else { return masterShown(loaded.image) }
    guard gif.imageCount >= 1, let first = CGImageSourceCreateImageAtIndex(gif.source, 0, nil) else { return .failed("setGifImage made no first frame") }
    guard let context = decodedContext(first) else { return .failed("no bitmap context for the frames") }
    let frame = { (order: Int) in CGImageSourceCreateImageAtIndex(gif.source, order, nil).map { UIImage(cgImage: $0) } }
    let show = { (image: UIImage) in
        if let cgImage = image.cgImage { context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)) }
    }
    show(UIImage(cgImage: first))
    if gif.imageSize <= SWIFTY_GIF_MEMORY_LIMIT_MB {
        gif.displayOrder.compactMap(frame).forEach(show)
    } else {
        for order in gif.displayOrder {
            if let image = frame(order) { show(image) }
        }
    }
    return .shown(width: first.width, height: first.height, bytes: first.width * first.height * 4 * source.frames)
}

private func masterShown(_ image: UIImage) -> ExperimentOutcome {
    guard let cgImage = image.cgImage else { return .failed("the picture has no CGImage") }
    guard let context = decodedContext(cgImage) else { return .failed("no bitmap context for the picture") }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
    return .shown(width: cgImage.width, height: cgImage.height, bytes: cgImage.width * cgImage.height * 4)
}

private func decodedContext(_ image: CGImage) -> CGContext? {
    let opaque = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
    return CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: alignedRowBytes(image.width),
        space: space,
        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | (opaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue
    )
}

private enum MasterImageFileType: CaseIterable {
    case jpeg
    case png
    case gif
    case webp

    var signatures: [[UInt8?]] {
        switch self {
        case .jpeg: [[0xFF, 0xD8, 0xFF]]
        case .png: [[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]]
        case .gif: [masterAscii("GIF87a"), masterAscii("GIF89a")]
        case .webp: [masterAscii("RIFF") + [nil, nil, nil, nil] + masterAscii("WEBP")]
        }
    }

    func matches(_ data: Data) -> Bool {
        signatures.contains { signature in
            data.count >= signature.count && zip(signature, data).allSatisfy { b, d in b == nil || b == d }
        }
    }
}

private func isMasterImageFile(_ data: Data) -> Bool {
    MasterImageFileType.allCases.contains { $0.matches(data) }
}

private func masterAscii(_ s: String) -> [UInt8?] {
    s.utf8.map { $0 }
}

private func masterDropImagePrefix(_ s: String) -> String {
    masterDropPrefix(masterDropPrefix(s, "data:image/png;base64,"), "data:image/jpg;base64,")
}

private func masterDropPrefix(_ s: String, _ prefix: String) -> String {
    s.hasPrefix(prefix) ? String(s.dropFirst(prefix.count)) : s
}

private func masterSaveImage(_ uiImage: UIImage) -> Data? {
    let hasAlpha = imageHasAlpha(uiImage)
    return masterResizeImageToDataSize(uiImage, maxDataSize: MAX_IMAGE_SIZE, hasAlpha: hasAlpha)
}

private func masterSaveImageFile(_ url: URL) -> Data? {
    var cPath = url.path.cString(using: .utf8)!
    guard let data = Data(base64Encoded: fromCString(chat_bench_master_resize_image_file(&cPath, Int32(MAX_IMAGE_SIZE), -1)!)), !data.isEmpty else { return nil }
    return data
}

private func masterResizeImageFileToStrSize(_ url: URL, maxDataSize: Int64) -> String? {
    var cPath = url.path.cString(using: .utf8)!
    let str = fromCString(chat_bench_master_resize_image_file_uri(&cPath, Int32(maxDataSize))!)
    return str.isEmpty ? nil : str
}

private func masterResizeImageToDataSize(_ image: UIImage, maxDataSize: Int64, hasAlpha: Bool) -> Data? {
    let data = masterResizeImageWithCore(image, hasAlpha: hasAlpha) {
        chat_bench_master_resize_image($0, $1, Int32(maxDataSize), hasAlpha ? 1 : 0)
    }.flatMap { Data(base64Encoded: $0) }
    logger.debug("resizeImageToDataSize final \(data?.count ?? 0)")
    return data
}

private func masterResizeImageToStrSizeSync(_ image: UIImage, maxDataSize: Int64) -> String? {
    let str = masterResizeImageWithCore(image, hasAlpha: imageHasAlpha(image)) {
        chat_bench_master_resize_image_uri($0, $1, Int32(maxDataSize))
    }
    logger.debug("resizeImageToStrSize final \(str?.count ?? 0)")
    return str
}

private func masterResizeImageWithCore(_ image: UIImage, hasAlpha: Bool, _ resize: (UnsafeMutablePointer<CChar>, Int32) -> UnsafeMutablePointer<CChar>?) -> String? {
    let bounds = CGRect(origin: .zero, size: image.size)
    let img = image.imageOrientation == .up ? image : resizeImage(image, newBounds: bounds, drawIn: bounds, hasAlpha: hasAlpha)
    guard var data = hasAlpha ? img.pngData() : img.jpegData(compressionQuality: 0.85) else { return nil }
    let str = data.withUnsafeMutableBytes { fromCString(resize($0.baseAddress!.assumingMemoryBound(to: CChar.self), Int32($0.count))!) }
    return str.isEmpty ? nil : str
}

private enum GifParseError: Error {
    case noImages
    case noProperties
    case noGifDictionary
    case noTimingInfo
}

private struct SwiftyGifTimeline {
    let source: CGImageSource
    let imageCount: Int
    let displayOrder: [Int]
    let imageSize: Int

    static func parse(_ data: Data, _ maximumFramesPerSecond: Int) throws -> SwiftyGifTimeline? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let (imageCount, displayOrder) = frameDelay(try delayTimes(source), maximumFramesPerSecond)
        let imageSize = CGImageSourceCreateImageAtIndex(source, 0, nil).map { first in
            let size = UIImage(cgImage: first).size
            return Int(size.height * size.width * 4) * imageCount / 1_000_000
        }
        return SwiftyGifTimeline(source: source, imageCount: imageCount, displayOrder: displayOrder, imageSize: imageSize ?? 0)
    }

    private static func delayTimes(_ source: CGImageSource) throws -> [Float] {
        let imageCount = CGImageSourceGetCount(source)
        guard imageCount > 0 else { throw GifParseError.noImages }
        let imageProperties = try (0..<imageCount).map { i in
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, i, nil) else { throw GifParseError.noProperties }
            return properties
        }
        let frameProperties = try imageProperties.map { properties -> CFDictionary in
            guard let value = CFDictionaryGetValue(properties, Unmanaged.passUnretained(kCGImagePropertyGIFDictionary).toOpaque()) else { throw GifParseError.noGifDictionary }
            return unsafeBitCast(value, to: CFDictionary.self)
        }
        return try frameProperties.map { gif in
            if let unclamped = delay(CFDictionaryGetValue(gif, Unmanaged.passUnretained(kCGImagePropertyGIFUnclampedDelayTime).toOpaque())), unclamped >= 1e-6 {
                return unclamped
            }
            if let clamped = delay(CFDictionaryGetValue(gif, Unmanaged.passUnretained(kCGImagePropertyGIFDelayTime).toOpaque())) {
                return clamped
            }
            throw GifParseError.noTimingInfo
        }
    }

    private static func delay(_ pointer: UnsafeRawPointer?) -> Float? {
        pointer.flatMap { (unsafeBitCast($0, to: AnyObject.self) as? NSNumber)?.floatValue }
    }

    private static func frameDelay(_ frameDelays: [Float], _ maximumFramesPerSecond: Int) -> (imageCount: Int, displayOrder: [Int]) {
        var delays = frameDelays
        var displayRefreshFactors = [60, 30, 20, 15, 12, 10, 6, 5, 4, 3, 2, 1]
        if maximumFramesPerSecond == 120 { displayRefreshFactors.insert(maximumFramesPerSecond, at: 0) }
        let displayRefreshDelayTime = displayRefreshFactors.map { Float($0) / Float(displayRefreshFactors[0]) }
        for i in delays.indices.dropFirst() { delays[i] += delays[i - 1] }
        for (i, delayTime) in displayRefreshDelayTime.enumerated() {
            let displayPosition = delays.map { Int($0 / delayTime) }
            var frameLoseCount: Float = 0
            for j in displayPosition.indices.dropFirst() where displayPosition[j] == displayPosition[j - 1] {
                frameLoseCount += 1
            }
            if displayPosition.first == 0 { frameLoseCount += 1 }
            if frameLoseCount <= 0 || i == displayRefreshDelayTime.count - 1 {
                let imageCount = displayPosition.last ?? 0
                var displayOrder: [Int] = []
                var oldIndex = 0
                var newIndex = 1
                while newIndex <= imageCount && oldIndex < displayPosition.count {
                    if newIndex <= displayPosition[oldIndex] {
                        displayOrder.append(oldIndex)
                        newIndex += 1
                    } else {
                        oldIndex += 1
                    }
                }
                return (imageCount, displayOrder)
            }
        }
        return (0, [])
    }
}

enum ConditionPlacement {
    case mainThread
    case dedicated(cpuMask: UInt64, qos: Int32)
    case unavailable(String)

    var description: String {
        switch self {
        case .mainThread: "the main thread"
        case let .dedicated(cpuMask, qos): String(format: "a dedicated thread, CPU mask 0x%llx, QoS 0x%x", cpuMask, qos)
        case let .unavailable(reason): "unavailable: \(reason)"
        }
    }

    var available: Bool {
        if case .unavailable = self { return false }
        return true
    }

    func allows(_ cpu: Int32) -> Bool {
        guard case let .dedicated(cpuMask, _) = self else { return false }
        return (0...63).contains(cpu) && (cpuMask >> UInt64(cpu)) & 1 == 1
    }
}

private protocol ExperimentThread {
    func call<T>(_ work: @escaping () -> T) -> T
    func close()
}

private final class MainExperimentThread: ExperimentThread {
    func call<T>(_ work: @escaping () -> T) -> T {
        DispatchQueue.main.sync(execute: work)
    }

    func close() {}
}

private final class DedicatedExperimentThread: ExperimentThread {
    private let requested = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)
    private var job: (() -> Void)?
    private var closing = false

    init(_ name: String) {
        let thread = Thread { [self] in serve() }
        thread.name = name
        thread.stackSize = 16 << 20
        thread.start()
    }

    func call<T>(_ work: @escaping () -> T) -> T {
        var result: T?
        job = { result = work() }
        requested.signal()
        finished.wait()
        job = nil
        return result!
    }

    func close() {
        closing = true
        requested.signal()
    }

    private func serve() {
        while true {
            requested.wait()
            if closing { return }
            job?()
            finished.signal()
        }
    }
}

private struct GroupSide {
    let side: ExperimentSide
    let work: () throws -> ExperimentOutcome
}

private struct ExperimentGroup {
    let operation: ExperimentOperation
    let source: ExperimentSource
    let condition: ExperimentCondition
    let sides: [GroupSide]
}

private final class SideState {
    let side: GroupSide
    var blocks = 0
    var attempts = 0
    var measuredNanos: Int64 = 0
    var done = false
    private var count = 0
    private var mean = 0.0
    private var squares = 0.0

    init(_ side: GroupSide) {
        self.side = side
    }

    func include(_ wallNanos: Int64) {
        count += 1
        let delta = Double(wallNanos) - mean
        mean += delta / Double(count)
        squares += delta * (Double(wallNanos) - mean)
    }

    func stops(_ operation: ExperimentOperation, _ blockNanos: Int64) -> Bool {
        attempts >= operation.maxOperations || measuredNanos + blockNanos >= SIDE_NANOS || (count >= operation.minOperations && precise())
    }

    private func precise() -> Bool {
        count >= 2 && CONFIDENCE_Z * (squares / Double(count - 1) / Double(count)).squareRoot() <= PRECISION * mean
    }
}

private struct Measured {
    let outcome: ExperimentOutcome
    let startedNanos: Int64
    let wallNanos: Int64
    let threadCpuNanos: Int64
    let processCpuNanos: Int64
    let workerCpuNanos: Int64
    let instanceNanos: Int64
    let firstCpu: Int32
    let lastCpu: Int32
}

final class ExperimentResults {
    private let file: FileHandle
    private let stream: ([String]) -> Void
    private var pending: [String] = []
    private(set) var samples = 0
    private(set) var excluded = 0

    init(_ url: URL, stream: @escaping ([String]) -> Void) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw ExperimentError("unable to create \(url.path)") }
        file = try FileHandle(forWritingTo: url)
        self.stream = stream
    }

    func line(_ kind: String, _ fields: Any?...) {
        let values = fields.map { field in
            field.map { "\($0)".replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") } ?? ""
        }
        pending.append(([kind] + values).joined(separator: "\t"))
    }

    func counted(_ excludedSample: Bool) {
        samples += 1
        if excludedSample { excluded += 1 }
    }

    func flush() {
        if pending.isEmpty { return }
        try? file.write(contentsOf: Data(pending.map { $0 + "\n" }.joined().utf8))
        stream(pending.map { "EXPERIMENT \($0)" })
        pending.removeAll()
    }

    func close() {
        flush()
        try? file.close()
    }
}

private final class ExperimentSources {
    private let directory: URL
    private var byName: [String: ExperimentSource] = [:]
    private(set) var made: [ExperimentSource] = []
    private(set) var generated: [String] = []
    private(set) var bundled: [String] = []

    init(_ directory: URL) {
        self.directory = directory
    }

    func source(_ name: String) throws -> ExperimentSource {
        if let source = byName[name] { return source }
        let source = try make(name)
        byName[name] = source
        made.append(source)
        return source
    }

    private func make(_ name: String) throws -> ExperimentSource {
        switch name {
        case "png-1179x2556": return try screenshot(name, 1179, 2556, alpha: false)
        case "png-1179x2556-alpha": return try screenshot(name, 1179, 2556, alpha: true)
        case "jpeg-sent": return try sent(name, source("jpeg-4032x3024"))
        case "png-sent": return try sent(name, source("png-1179x2556-alpha"))
        case "jpeg-preview": return try preview(name, source("jpeg-4032x3024"))
        case "png-preview": return try preview(name, source("png-1179x2556-alpha"))
        case "gif-480x360": return try gif(name)
        case "webp-480x360": return try bundledWebp(name, BENCH_ANIMATION_WIDTH, BENCH_ANIMATION_HEIGHT, frames: ANIMATION_FRAMES)
        default:
            guard let photo = PHOTO_SOURCES.first(where: { $0.name == name }) else { throw ExperimentError("unknown source \(name)") }
            return try self.photo(photo.name, photo.format, photo.width, photo.height, photo.seed)
        }
    }

    private func photo(_ name: String, _ format: StillFormat, _ width: Int, _ height: Int, _ seed: Int) throws -> ExperimentSource {
        if format == .webp { return try bundledWebp(name, width, height, frames: 1) }
        let file = try cached("\(name).\(format.rawValue)") {
            let pixels = PhotoPixels(width: width, height: height, seed: seed)
            return try encodeStill(format, width, height, alpha: false, pixels.row)
        }
        return ExperimentSource(name: name, format: format.rawValue, width: width, height: height, frames: 1, file: file, input: file.path)
    }

    private func screenshot(_ name: String, _ width: Int, _ height: Int, alpha: Bool) throws -> ExperimentSource {
        let file = try cached("\(name).png") {
            let pixels = ScreenshotPixels(width: width, height: height, alpha: alpha)
            return try encodeStill(.png, width, height, alpha: alpha, pixels.row)
        }
        return ExperimentSource(name: name, format: StillFormat.png.rawValue, width: width, height: height, frames: 1, file: file, input: file.path)
    }

    private func sent(_ name: String, _ original: ExperimentSource) throws -> ExperimentSource {
        let file = try cached("\(name).picture") {
            guard let picture = masterSaveImageFile(original.file) else { throw ExperimentError("master's pipeline returned no picture of \(original.name)") }
            return picture
        }
        let bytes = [UInt8](try Data(contentsOf: file))
        guard let size = stillSize(bytes) else { throw ExperimentError("\(name) is neither JPEG nor PNG") }
        return ExperimentSource(name: name, format: stillFormat(bytes), width: size.width, height: size.height, frames: 1, file: file, input: file.path)
    }

    private func preview(_ name: String, _ original: ExperimentSource) throws -> ExperimentSource {
        let file = try cached("\(name).txt") {
            guard let preview = masterResizeImageFileToStrSize(original.file, maxDataSize: EXPERIMENT_PREVIEW_MAX_SIZE) else { throw ExperimentError("master's pipeline returned no preview of \(original.name)") }
            return Data(preview.utf8)
        }
        let dataUri = try String(contentsOf: file, encoding: .utf8)
        let bytes = dataUriBytes(dataUri).map { [UInt8]($0) } ?? []
        guard let size = stillSize(bytes) else { throw ExperimentError("\(name) is neither JPEG nor PNG") }
        return ExperimentSource(name: name, format: stillFormat(bytes), width: size.width, height: size.height, frames: 1, file: file, input: dataUri)
    }

    private func gif(_ name: String) throws -> ExperimentSource {
        let file = try cached("\(name).gif") { benchGif(frames: ANIMATION_FRAMES, delayCentiseconds: ANIMATION_DELAY_CENTISECONDS) }
        return ExperimentSource(name: name, format: "gif", width: BENCH_ANIMATION_WIDTH, height: BENCH_ANIMATION_HEIGHT, frames: ANIMATION_FRAMES, file: file, input: file.path)
    }

    private func bundledWebp(_ name: String, _ width: Int, _ height: Int, frames: Int) throws -> ExperimentSource {
        guard let bundledFile = Bundle.main.url(forResource: name, withExtension: StillFormat.webp.rawValue, subdirectory: BUNDLED_SOURCES_DIR) else {
            throw ExperimentError("the app has no \(BUNDLED_SOURCES_DIR)/\(name).webp, which scripts/ci/device-farm/ios/build.sh adds")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("\(name).\(StillFormat.webp.rawValue)")
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: bundledFile, to: file)
        bundled.append(name)
        return ExperimentSource(name: name, format: StillFormat.webp.rawValue, width: width, height: height, frames: frames, file: file, input: file.path)
    }

    private func cached(_ fileName: String, _ make: () throws -> Data) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: file.path) {
            let partial = directory.appendingPathComponent("\(fileName).partial")
            try make().write(to: partial)
            try FileManager.default.moveItem(at: partial, to: file)
            generated.append(fileName)
        }
        return file
    }
}

private func encodeStill(_ format: StillFormat, _ width: Int, _ height: Int, alpha: Bool, _ row: (Int, inout [UInt32]) -> Void) throws -> Data {
    let rowBytes = width * 4
    let size = rowBytes * height
    let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
    var line = [UInt32](repeating: 0, count: width)
    for y in 0..<height {
        row(y, &line)
        var offset = y * rowBytes
        for argb in line {
            pixels[offset] = UInt8(argb >> 16 & 0xFF)
            pixels[offset + 1] = UInt8(argb >> 8 & 0xFF)
            pixels[offset + 2] = UInt8(argb & 0xFF)
            pixels[offset + 3] = UInt8(argb >> 24)
            offset += 4
        }
    }
    guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: size, releaseData: { _, data, _ in data.deallocate() }) else {
        pixels.deallocate()
        throw ExperimentError("no data provider for \(format.rawValue)")
    }
    guard let image = CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: rowBytes,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: (alpha ? CGImageAlphaInfo.last : .noneSkipLast).rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    ) else { throw ExperimentError("no CGImage for \(format.rawValue)") }
    let data = NSMutableData()
    let type = format == .jpeg ? UTType.jpeg : UTType.png
    guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw ExperimentError("ImageIO encodes no \(format.rawValue)") }
    let options = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: Double(format.quality) / 100] as CFDictionary : nil
    CGImageDestinationAddImage(destination, image, options)
    guard CGImageDestinationFinalize(destination) else { throw ExperimentError("ImageIO did not encode \(format.rawValue)") }
    return data as Data
}

final class KotlinRandom {
    private var x: Int32
    private var y: Int32
    private var z: Int32 = 0
    private var w: Int32 = 0
    private var v: Int32
    private var addend: Int32

    init(seed: Int64) {
        let seed1 = Int32(truncatingIfNeeded: seed)
        let seed2 = Int32(truncatingIfNeeded: seed >> 32)
        x = seed1
        y = seed2
        v = ~seed1
        addend = (seed1 << 10) ^ unsignedShift(seed2, 4)
        for _ in 0..<64 { _ = nextInt() }
    }

    func nextInt() -> Int32 {
        var t = x
        t = t ^ unsignedShift(t, 2)
        x = y
        y = z
        z = w
        let v0 = v
        w = v0
        t = (t ^ (t << 1)) ^ v0 ^ (v0 << 4)
        v = t
        addend = addend &+ 362_437
        return t &+ addend
    }

    func nextInt(_ until: Int32) -> Int32 {
        precondition(until > 0, "bound \(until) is not positive")
        if until & -until == until {
            let bitCount = Int32(31 - until.leadingZeroBitCount)
            return unsignedShift(nextInt(), 32 - bitCount) & ((-bitCount) >> 31)
        }
        var bits: Int32
        var value: Int32
        repeat {
            bits = unsignedShift(nextInt(), 1)
            value = bits % until
        } while bits &- value &+ (until &- 1) < 0
        return value
    }

    func shuffled<T>(_ list: [T]) -> [T] {
        var list = list
        for i in stride(from: list.count - 1, through: 1, by: -1) {
            list.swapAt(i, Int(nextInt(Int32(i + 1))))
        }
        return list
    }
}

final class ExperimentStream {
    private let connection: NWConnection?
    private let queue = DispatchQueue(label: "experiment-stream")

    init(port: UInt16?) {
        guard let port, let endpointPort = NWEndpoint.Port(rawValue: port) else {
            connection = nil
            return
        }
        let connection = NWConnection(host: .ipv4(.loopback), port: endpointPort, using: .tcp)
        let ready = DispatchSemaphore(value: 0)
        var connected = false
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connected = true
                ready.signal()
            case .failed, .cancelled:
                ready.signal()
            default:
                break
            }
        }
        connection.start(queue: queue)
        guard ready.wait(timeout: .now() + 60) == .success, connected else {
            connection.cancel()
            self.connection = nil
            return
        }
        let started = DispatchSemaphore(value: 0)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64) { _, _, _, _ in started.signal() }
        _ = started.wait(timeout: .now() + 600)
        self.connection = connection
    }

    func send(_ lines: [String]) {
        guard let connection else { return }
        let sent = DispatchSemaphore(value: 0)
        connection.send(content: Data(lines.map { $0 + "\n" }.joined().utf8), completion: .contentProcessed { _ in sent.signal() })
        sent.wait()
    }

    func close() {
        guard let connection else { return }
        let sent = DispatchSemaphore(value: 0)
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in sent.signal() })
        _ = sent.wait(timeout: .now() + 10)
        connection.cancel()
    }
}

private func threadScheduling() -> String {
    var qos = QOS_CLASS_UNSPECIFIED
    var relativePriority: Int32 = 0
    pthread_get_qos_class_np(pthread_self(), &qos, &relativePriority)
    return String(format: "qos 0x%x, relative priority %d", qos.rawValue, relativePriority)
}

private func machine() -> String {
    var name = utsname()
    uname(&name)
    return withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}

private func sysctlNumber(_ name: String) -> String {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? "\(value)" : "unreadable"
}

private func sysctlText(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unreadable" }
    var bytes = [CChar](repeating: 0, count: size)
    return sysctlbyname(name, &bytes, &size, nil, 0) == 0 ? String(cString: bytes) : "unreadable"
}

private func addressSpaceEnd() -> String {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return status == KERN_SUCCESS ? String(format: "%.3f GiB", Double(info.max_address) / Double(1 << 30)) : "unreadable"
}

private func stillFormat(_ bytes: [UInt8]) -> String {
    switch bytes.first {
    case 0x89: StillFormat.png.rawValue
    case 0xFF: StillFormat.jpeg.rawValue
    default: "unknown"
    }
}

private func stillSize(_ bytes: [UInt8]) -> (width: Int, height: Int)? {
    switch stillFormat(bytes) {
    case StillFormat.png.rawValue: bytes.count >= 24 ? (bigEndian(bytes, 16, 4), bigEndian(bytes, 20, 4)) : nil
    case StillFormat.jpeg.rawValue: jpegSize(bytes)
    default: nil
    }
}

private func jpegSize(_ bytes: [UInt8]) -> (width: Int, height: Int)? {
    var offset = 2
    while offset + 9 <= bytes.count {
        if bytes[offset] != 0xFF { return nil }
        let marker = bytes[offset + 1]
        if marker == 0xFF {
            offset += 1
        } else if (0xC0...0xCF).contains(marker) && marker != 0xC4 && marker != 0xC8 && marker != 0xCC {
            return (bigEndian(bytes, offset + 7, 2), bigEndian(bytes, offset + 5, 2))
        } else {
            offset += 2 + bigEndian(bytes, offset + 2, 2)
        }
    }
    return nil
}

private func bigEndian(_ bytes: [UInt8], _ offset: Int, _ count: Int) -> Int {
    (0..<count).reduce(0) { $0 << 8 | Int(bytes[offset + $1]) }
}

private func dataUriBytes(_ dataUri: String) -> Data? {
    guard let range = dataUri.range(of: ";base64,") else { return Data(base64Encoded: dataUri) }
    return Data(base64Encoded: String(dataUri[range.upperBound...]))
}

private func fileSize(_ file: URL) throws -> Int64 {
    (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? -1
}

private func sha256(_ file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 16), !chunk.isEmpty {
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

private func sha256(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}
#endif
