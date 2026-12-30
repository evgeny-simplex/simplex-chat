#if PICTURE_BENCH
import CryptoKit
import ImageIO
import UIKit
import UniformTypeIdentifiers

private let EXPERIMENT_SOURCES_DIR = "picture-experiment-sources-2"
private let EXPERIMENT_DATABASE_DIR = "picture-experiment-database"
private let BUNDLED_SOURCES_DIR = "PictureExperimentSources"
private let EXPERIMENT_PREVIEW_MAX_SIZE: Int64 = 14000
private let SIDE_NANOS: Int64 = 60_000_000_000
private let PRECISION = 0.05
private let MIN_TIMED_BLOCKS = 5
private let MEMORY_OPERATIONS = 2
private let THERMAL_WAIT_NANOS: Int64 = 120_000_000_000
private let THERMAL_WAIT_LAUNCH_NANOS: Int64 = 300_000_000_000
private let IDLE_NANOS: Int64 = 3_000_000_000
private let EXCLUDED_MISPLACED = 1
private let EXCLUDED_FAILED = 2
private let ROW_ALIGNMENT = 64
private let SWIFTY_GIF_MEMORY_LIMIT_MB = 50
private let PREPARE_OPTIONS = #"{"picked":true,"square":false,"picture":{"maxSize":261120,"format":"auto"},"previewMaxSize":14000}"#

private func appDirectory(_ directory: FileManager.SearchPathDirectory) -> URL {
    FileManager.default.urls(for: directory, in: .userDomainMask)[0]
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
    var blockOperations: Int { minOperations / MIN_TIMED_BLOCKS }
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
    var cryptoArgs: CryptoFileArgs? = nil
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

public struct ExperimentParameters {
    let operations: [ExperimentOperation]
    let conditions: [ExperimentCondition]
    let seed: Int64
    let repeatFraction: Double
    let deadline: Int?
    let encrypted: Bool
    let memory: MemoryMeasurement?
    let out: URL

    public static func parse(_ argument: (String) -> String?) throws -> ExperimentParameters? {
        func value(_ name: String) -> String? {
            argument(name).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let out = value("out") else { return nil }
        let repeatFraction = try value("repeat").map { try number($0) { Double($0) } } ?? 0.05
        guard (0...1).contains(repeatFraction) else { throw ExperimentError("repeat \(repeatFraction) is outside 0..1") }
        let deadline = try value("deadline").map { try number($0) { Int($0) } }
        if let deadline, deadline < 0 { throw ExperimentError("deadline \(deadline) is negative") }
        let encrypted = try value("encrypted").map { try number($0) { Int($0) } } ?? 1
        guard encrypted == 0 || encrypted == 1 else { throw ExperimentError("encrypted \(encrypted) is neither 0 nor 1") }
        return ExperimentParameters(
            operations: try value("operations")?.components(separatedBy: ",").map { try named($0, ExperimentOperation.self) } ?? ExperimentOperation.allCases,
            conditions: try value("conditions")?.components(separatedBy: ",").map { try named($0, ExperimentCondition.self) } ?? ExperimentCondition.allCases,
            seed: try value("seed").map { try number($0) { Int64($0) } } ?? 0,
            repeatFraction: repeatFraction,
            deadline: deadline,
            encrypted: encrypted == 1,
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

public final class PictureExperiment {
    private let parameters: ExperimentParameters
    private let started = experimentNanos()
    private let device = machine()
    private let maximumFramesPerSecond: Int
    private let results: ExperimentResults
    private let sources: ExperimentSources
    private var threads: [ExperimentCondition: ExperimentThread] = [:]
    private var placements: [(condition: ExperimentCondition, placement: ConditionPlacement)] = []
    private var outputs = Set<String>()
    private var failures = Set<String>()
    private var startThermal: ThermalState?
    private var thermalWaitLeft = THERMAL_WAIT_LAUNCH_NANOS

    public init(_ parameters: ExperimentParameters, maximumFramesPerSecond: Int, stream: @escaping ([String]) -> Void) throws {
        self.parameters = parameters
        self.maximumFramesPerSecond = maximumFramesPerSecond
        results = try ExperimentResults(parameters.out, stream: stream)
        sources = ExperimentSources(appDirectory(.cachesDirectory).appendingPathComponent(EXPERIMENT_SOURCES_DIR, isDirectory: true))
    }

    public func run() {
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
            let failure = placementFailure(condition, placement) ?? checkSandboxPlacement(condition)
            placements.append((condition, failure.map(ConditionPlacement.unavailable) ?? placement))
        }
    }

    private func placementFailure(_ condition: ExperimentCondition, _ placement: ConditionPlacement) -> String? {
        switch placement {
        case .mainThread:
            return nil
        case let .dedicated(cpuMask, qos):
            let status = thread(condition).call { chat_bench_set_thread(cpuMask, qos) }
            return status == 0 ? nil : "chat_bench_set_thread returned \(status)"
        case let .unavailable(reason):
            return reason
        }
    }

    private func checkSandboxPlacement(_ condition: ExperimentCondition) -> String? {
        let check = thread(condition).call { chat_bench_sandbox_placement().map(fromCString) }
        results.line("DEVICE", "placement_check_\(condition.rawValue)", check)
        let placement = check.flatMap { try? jsonDecoder.decode(SandboxPlacement.self, from: Data($0.utf8)) }
        return placement?.workerTookQoS == true ? nil : "the sandbox's worker did not take the QoS of the condition's thread"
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
        results.line("DEVICE", "clock", "clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), in ns, which counts sleep as CLOCK_BOOTTIME does")
        results.line("DEVICE", "operations", parameters.operations.map(\.rawValue).joined(separator: ","))
        results.line("DEVICE", "conditions", parameters.conditions.map(\.rawValue).joined(separator: ","))
        results.line("DEVICE", "seed", parameters.seed)
        results.line("DEVICE", "repeat", parameters.repeatFraction)
        results.line("DEVICE", "deadline", parameters.deadline)
        results.line("DEVICE", "encrypted", parameters.encrypted ? 1 : 0)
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
        results.line("DEVICE", "thermal_wait", "after each group's pause, the experiment's thread waits until ProcessInfo's thermalState is nominal, 0, read every second, at most \(THERMAL_WAIT_NANOS / 1_000_000_000) s per group and \(THERMAL_WAIT_LAUNCH_NANOS / 1_000_000_000) s over the launch; the GROUP line's thermal status is the state when the group starts")
        results.line("DEVICE", "sandbox_placement", "chat_bench_configure 1: at each call the worker takes the caller's QoS, and the call's limits are measured in the worker's processor time, with a cap of 60 s of elapsed time; placement_check_<condition>: chat_bench_sandbox_placement from the condition's thread, and a condition whose worker's QoS differs from its thread's fails")
        results.line("DEVICE", "sandbox_build", chat_bench_sandbox_build().map(fromCString))
        results.line("DEVICE", "excluded", "\(EXCLUDED_MISPLACED): a sandbox call of the operation ran on a worker that did not take the caller's placement, by chat_bench_sandbox_calls; \(EXCLUDED_FAILED): the operation failed, or the condition's placement failed and the operation did not run")
        results.line("DEVICE", "warm_up", "the first block of each side is written as its BLOCK line only")
        let showing = ExperimentOperation.row
        let sending = ExperimentOperation.send
        results.line("DEVICE", "timed_blocks", "a timed block ends after \(showing.blockNanos / 1_000_000_000) s for showing and \(sending.blockNanos / 1_000_000_000) s for sending, and after the side's first block also after a fifth of the side's minimum of operations, \(showing.blockOperations) for showing and \(sending.blockOperations) for sending, so that a side with its minimum of operations has at least \(MIN_TIMED_BLOCKS) timed blocks; once a side of an operation for showing has stopped, it runs one operation, without SAMPLE and BLOCK lines, in its place of each later round of the sides that have not, so that their blocks follow other sides' operations as in the alternation")
        results.line("DEVICE", "stopping_rule", "a side stops when the 95% interval of its mean, by Student's t with n-1 degrees of freedom, is within \(Int(PRECISION * 100))% of the mean after \(showing.minOperations) operations for showing and \(sending.minOperations) for sending, at \(showing.maxOperations) and \(sending.maxOperations) operations, or after \(SIDE_NANOS / 1_000_000_000) s of its sampled blocks")
        results.line("DEVICE", "idle", "a pause of \(IDLE_NANOS / 1_000_000_000) s of the experiment's thread before each group's thermal wait and GROUP line, written as its IDLE line with the process's CPU ns over it")
        let energyOperations = ExperimentOperation.allCases.filter(\.shows).map(\.rawValue).joined(separator: ", ")
        results.line("DEVICE", "energy_blocks", "after the timed blocks of \(energyOperations), 2 blocks of \(ExperimentOperation.row.blockNanos / 1_000_000_000) s of each side with included operations, in mirrored order of the sides, each one call on the condition's thread that repeats the side's operation until the block's length has passed since its start, without the clock and counter reads of a timed operation, with the 8th BLOCK field energy and without SAMPLE lines; the other blocks have it timed")
        results.line("DEVICE", "instance_ns", "ns creating and freeing sandbox instances, from chat_bench_sandbox_totals")
        results.line("DEVICE", "cpu", "the CPU where the worker's last sandbox call of the operation ended, by chat_bench_sandbox_calls; for an operation without sandbox calls, the CPU of the calling thread after it, by chat_bench_current_cpu; empty when -1")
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
            ("rts_options", rtsOptions()),
            ("process", "the app built with PICTURE_BENCH, launched with the experiment's arguments by the UI test PictureExperimentUITests; the app's haskell_init, with the arguments of rts_options, the chat not started; for chat_encrypt_file, a chat controller of a temporary database in background mode, whose agent runs only its subscriber thread, created before the first group when a source is encrypted"),
            ("main_thread", "the app's main thread, by DispatchQueue.main.sync for each operation"),
            ("master_send", "chat_bench_master_resize_image_file_uri(path, 14000), then chat_bench_master_resize_image_file(path, 261120, -1) decoded from base64, as master's imagePreview and saveImageFile; " +
                "for an output either returns empty, as for WebP: UIImage(data:) of the file, made once for both outputs, then imageHasAlpha, jpegData(0.85) or pngData, " +
                "and chat_bench_master_resize_image_uri or chat_bench_master_resize_image, as master's resizeImageToStrSize and saveImage; " +
                "without the reads, UIImage(data:) and the file copy of master's loadImageFileFromURL at the pick, and without the file write"),
            ("master_row", "getFileData, which reads an encrypted file with readCryptoFile (chat_read_file), isImageFile, UIImage(data:) and SwiftyGif's setGifFromData, then UIImage(data:) again, as master's getLoadedImage; " +
                "the decode, which master defers to drawing, forced by drawing the CGImage into a bitmap context of its size"),
            ("master_full", "as master_row, as master shows the same full-size picture in the chat and in full screen"),
            ("master_preview", "Data(base64Encoded:) and UIImage(data:) of master's imageFromBase64 without its cache, the decode forced as in master_row"),
            ("master_anim", "GIF: master's getLoadedImage, then the ImageIO calls of SwiftyGif 5e86193: setGifFromData at levelOfIntegrity 1, the first frame of setGifImage, " +
                "and CGImageSourceCreateImageAtIndex for each entry of its display order, all before the first is shown when they fit the 50 MB of prepareCache, " +
                "else each before it is shown; the first frame and each entry drawn into one bitmap context of the frame's size, the entry k at k intervals after the first frame and the cache, the interval of an entry being the one that SwiftyGif's display refresh factor gives at the screen's maximum frame rate, so that the wall time is paced and the sides compare by processor time and energy; " +
                "animated WebP: its first frame only, as master shows it, the decode forced as in master_row"),
            ("sandbox_show", "chat_image_open, with the key and nonce of an encrypted file, in a box of master's size, chat_image_next_frame as BGRA into a buffer of the size it reports, with rows aligned to \(ROW_ALIGNMENT) bytes, chat_image_close; an animation's frame decoded at the sum of the durations of the frames before it, each as chat_image_next_frame returned it, as 100 ms when 10 ms or less and at least 20 ms, as the app's player takes it, so that the wall time is paced"),
            ("sandbox_send", "chat_prepare_image(path, -1, picked, the picture within 261120 bytes as auto, the preview within 14000), the JSON and the picture's base64 decoded"),
            ("sources", "JPEG at quality 0.9 and PNG encoded by ImageIO at the start; GIF by the runner's own encoder; WebP bundled in the app; with encrypted 1, the files of row, full and anim encrypted by chat_encrypt_file, as master's apps store received files, and read by both sides with their key and nonce inside the timer"),
            ("sources_webp", manifest?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "no manifest"),
        ]
    }

    private func runGroups() throws {
        let groups = try buildGroups()
        try writeSources()
        let random = KotlinRandom(seed: parameters.seed)
        let first = random.shuffled(Array(groups.indices))
        let again = Array(random.shuffled(first).prefix(Int(ceil(Double(groups.count) * parameters.repeatFraction))))
        var scheduled = first.enumerated().map { ($0.element, $0.element, $0.offset, 1) }
        scheduled += again.enumerated().map { ($0.element, groups.count + $0.offset, first.count + $0.offset, 2) }
        let deadline = parameters.deadline.map { started + Int64($0) * 1_000_000_000 }
        var ran = 0
        for (index, id, order, run) in scheduled {
            if let deadline, experimentNanos() >= deadline { break }
            try runGroup(groups[index], id, order, run)
            ran += 1
        }
        if ran < scheduled.count { results.line("DEVICE", "deadline_reached", "\(scheduled.count - ran) of \(scheduled.count) groups not started") }
        results.line("DEVICE", "sandbox_instances_created", sandboxCounters { chat_bench_sandbox_totals($0) }[0])
        results.line("END", ran, results.samples, results.excluded)
    }

    private func buildGroups() throws -> [ExperimentGroup] {
        var masterAbsent: [String] = []
        var firstFrameOnly: [String] = []
        var groups: [ExperimentGroup] = []
        for operation in parameters.operations {
            for name in operation.sources {
                let source = try operationSource(operation, name)
                let sides = operation.sides.compactMap { side in sideWork(side, operation, source).map { GroupSide(side: side, work: $0) } }
                if !sides.contains(where: { $0.side == .master }) { masterAbsent.append("\(operation.rawValue)/\(name)") }
                if operation == .anim && source.format == StillFormat.webp.rawValue { firstFrameOnly.append("\(operation.rawValue)/\(name)") }
                groups += parameters.conditions.filter { operation.shows || $0 != .main }.map { ExperimentGroup(operation: operation, source: source, condition: $0, sides: sides) }
            }
        }
        results.line("DEVICE", "master_absent", masterAbsent.joined(separator: ","))
        results.line("DEVICE", "master_first_frame_only", firstFrameOnly.joined(separator: ","))
        return groups
    }

    private func operationSource(_ operation: ExperimentOperation, _ name: String) throws -> ExperimentSource {
        try parameters.encrypted && [ExperimentOperation.row, .full, .anim].contains(operation) ? sources.encrypted(name) : sources.source(name)
    }

    private func writeSources() throws {
        for source in sources.made {
            let size = try fileLength(source.file)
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
        case .row, .full: return sandboxShow(source, origin: 0, box: box, animation: false)
        case .preview: return sandboxShow(source, origin: 2, box: box, animation: false)
        case .anim: return sandboxShow(source, origin: 0, box: box, animation: true)
        }
    }

    private func masterSize(_ source: ExperimentSource) -> (width: Int, height: Int) {
        (source.width, source.height)
    }

    private func masterSide(_ operation: ExperimentOperation, _ source: ExperimentSource) -> (() throws -> ExperimentOutcome)? {
        let maximumFramesPerSecond = maximumFramesPerSecond
        switch operation {
        case .send: return { masterSendPicked(source.file) }
        case .row, .full: return { try masterLoadedImage(source, maximumFramesPerSecond).map { masterShown($0.image) } ?? .failed("getLoadedImage returned no picture") }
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

    private func sandboxShow(_ source: ExperimentSource, origin: Int32, box: (width: Int, height: Int), animation: Bool) -> () throws -> ExperimentOutcome {
        {
            var info = chat_image_info()
            let image = sandboxOpen(source, origin, box, &info)
            let status = info.status
            guard status == 0 || status == 3 || status == 4, let image else { return .failed("opened with status \(status)") }
            defer { chat_image_close(image) }
            if animation && status != 4 { return .failed("opened with status \(status), not as an animation") }
            return sandboxFrames(image, info, frames: animation ? Int(info.frame_count) : 1)
        }
    }

    private func runGroup(_ group: ExperimentGroup, _ id: Int, _ order: Int, _ run: Int) throws {
        let idleStart = experimentNanos()
        let idleCpu = chat_bench_process_cpu_ns()
        waitUntil(idleStart + IDLE_NANOS)
        results.line("IDLE", id, idleStart, experimentNanos(), chat_bench_process_cpu_ns() - idleCpu)
        let thermal = awaitThermal()
        results.line("GROUP", id, group.operation.rawValue, group.source.name, group.condition.rawValue, order, thermal?.status, "", "")
        results.flush()
        let states = KotlinRandom(seed: parameters.seed + Int64(id)).shuffled(group.sides).map(SideState.init)
        var forward = true
        while states.contains(where: { !$0.done }) {
            for state in forward ? states : Array(states.reversed()) {
                if !state.done {
                    try runBlock(group, id, run, state)
                } else if group.operation.shows && states.contains(where: { !$0.done }) {
                    runUnsampledOperation(group, state)
                }
            }
            forward.toggle()
        }
        if group.operation.shows {
            let included = states.filter { $0.count > 0 }
            for state in included + included.reversed() {
                runEnergyBlock(group, id, state)
            }
        }
    }

    private func thermal() -> ThermalState {
        ThermalState(status: ProcessInfo.processInfo.thermalState.rawValue)
    }

    private func awaitThermal() -> ThermalState? {
        guard startThermal != nil else { return nil }
        let start = experimentNanos()
        let deadline = start + min(THERMAL_WAIT_NANOS, thermalWaitLeft)
        defer { thermalWaitLeft -= experimentNanos() - start }
        while true {
            let now = thermal()
            if now.status == 0 || experimentNanos() >= deadline { return now }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private func runBlock(_ group: ExperimentGroup, _ id: Int, _ run: Int, _ state: SideState) throws {
        if let failure = placementFailure(group.condition, placement(group.condition)) {
            let now = experimentNanos()
            let notRun = Measured(outcome: .failed("placement: \(failure)"), startedNanos: now, wallNanos: 0, threadCpuNanos: 0, processCpuNanos: 0, workerCpuNanos: 0, instanceNanos: 0, cpu: -1, misplacedCalls: 0)
            writeSample(group, id, run, state, notRun, EXCLUDED_FAILED)
            state.attempts += 1
            state.done = true
            writeBlock(id, state, now, now, 0, nil, .timed)
            return
        }
        let thread = self.thread(group.condition)
        if let instances = state.side.side.sandboxInstances { chat_bench_configure(1, instances) }
        let sampled = state.blocks > 0
        let energyStart = chat_bench_energy_nj()
        let start = experimentNanos()
        var operations = 0
        while true {
            let work = state.side.work
            let measured = thread.call { measure(work) }
            operations += 1
            let elapsed = experimentNanos() - start
            if sampled {
                let excluded = exclusion(measured)
                writeSample(group, id, run, state, measured, excluded)
                state.attempts += 1
                if excluded == 0 { state.include(measured.wallNanos) }
                if state.stops(group.operation, elapsed) {
                    state.done = true
                    break
                }
            }
            if elapsed >= group.operation.blockNanos || (sampled && operations == group.operation.blockOperations) { break }
        }
        let end = experimentNanos()
        let energyNj = energySince(energyStart)
        if sampled { state.measuredNanos += end - start }
        writeBlock(id, state, start, end, operations, energyNj, .timed)
    }

    private func runEnergyBlock(_ group: ExperimentGroup, _ id: Int, _ state: SideState) {
        if let failure = placementFailure(group.condition, placement(group.condition)) {
            recordFailure(group, state.side.side, "placement before an energy block: \(failure)")
            return
        }
        let thread = self.thread(group.condition)
        if let instances = state.side.side.sandboxInstances { chat_bench_configure(1, instances) }
        let work = state.side.work
        let blockNanos = group.operation.blockNanos
        let energyStart = chat_bench_energy_nj()
        let start = experimentNanos()
        let repeated = thread.call { repeatOperations(work, from: start, for: blockNanos) }
        let end = experimentNanos()
        let energyNj = energySince(energyStart)
        if let failure = repeated.failure { recordFailure(group, state.side.side, "in an energy block: \(failure)") }
        writeBlock(id, state, start, end, repeated.operations, energyNj, .energy)
    }

    private func runUnsampledOperation(_ group: ExperimentGroup, _ state: SideState) {
        if let instances = state.side.side.sandboxInstances { chat_bench_configure(1, instances) }
        let work = state.side.work
        if case let .failed(reason) = thread(group.condition).call({ perform(work) }) {
            recordFailure(group, state.side.side, "between other sides' blocks: \(reason)")
        }
    }

    private func writeBlock(_ id: Int, _ state: SideState, _ start: Int64, _ end: Int64, _ operations: Int, _ energyNj: Int64?, _ purpose: BlockPurpose) {
        results.line("BLOCK", id, state.side.side.rawValue, state.blocks, start, end, operations, energyNj, purpose.rawValue)
        state.blocks += 1
        results.flush()
    }

    private func exclusion(_ measured: Measured) -> Int {
        if case .failed = measured.outcome { return EXCLUDED_FAILED }
        return measured.misplacedCalls > 0 ? EXCLUDED_MISPLACED : 0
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
            recordFailure(group, side, reason)
            output = (nil, nil, nil)
        }
        results.line(
            "SAMPLE", device, run, id, group.operation.rawValue, group.source.name, group.condition.rawValue, side.rawValue, state.blocks, state.attempts, excluded,
            measured.wallNanos, measured.threadCpuNanos, measured.processCpuNanos, measured.workerCpuNanos, measured.instanceNanos, measured.cpu >= 0 ? measured.cpu : nil, "",
            output.width, output.height, output.bytes, measured.startedNanos
        )
        results.counted(excluded != 0)
    }

    private func recordFailure(_ group: ExperimentGroup, _ side: ExperimentSide, _ reason: String) {
        let key = "failure:\(group.operation.rawValue):\(group.source.name):\(side.rawValue):\(group.condition.rawValue)"
        if failures.insert(key).inserted { results.line("DEVICE", key, reason) }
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
        let source = try operationSource(memory.operation, memory.source)
        try writeSources()
        guard sources.generated.isEmpty else { throw ExperimentError("the peak-memory launch generated \(sources.generated.joined(separator: ", ")), which the groups' launch makes before it") }
        guard let work = sideWork(memory.side, memory.operation, source) else { throw ExperimentError("\(memory.operation.rawValue)/\(memory.source) has no \(memory.side.rawValue) side here") }
        guard case .dedicated = placement(.background) else { throw ExperimentError("the background condition is \(placement(.background).description)") }
        let thread = self.thread(.background)
        if let instances = memory.side.sandboxInstances { chat_bench_configure(1, instances) }
        results.line("DEVICE", "memory_operations", "\(MEMORY_OPERATIONS) consecutive operations of the side on the source, on the background condition's thread; MEMORY: the peak footprint over them, then the footprint before them and after the last one's close, each read as the peak just after its reset")
        results.line("DEVICE", "memory_reset", chat_bench_reset_peak_memory())
        let afterReset = chat_bench_peak_memory()
        results.line("DEVICE", "memory_after_reset_bytes", afterReset)
        let failures = (0..<MEMORY_OPERATIONS).compactMap { _ in
            thread.call { () -> String? in
                if case let .failed(reason) = measure(work).outcome { return reason }
                return nil
            }
        }
        let peak = chat_bench_peak_memory()
        let afterClose = chat_bench_reset_peak_memory() == 0 ? chat_bench_peak_memory() : nil
        if let failure = failures.first { results.line("DEVICE", "failure:\(memory.operation.rawValue):\(memory.source):\(memory.side.rawValue):background", failure) }
        results.line("MEMORY", memory.operation.rawValue, memory.source, memory.side.rawValue, peak, afterReset, afterClose)
        results.line("END", 0, 0, 0)
    }
}

private func measure(_ work: () throws -> ExperimentOutcome) -> Measured {
    _ = sandboxCounters { chat_bench_sandbox_calls($0) }
    let totals = sandboxCounters { chat_bench_sandbox_totals($0) }
    let processCpu = chat_bench_process_cpu_ns()
    let threadCpu = chat_bench_thread_cpu_ns()
    let started = experimentNanos()
    let outcome = perform(work)
    let ended = experimentNanos()
    let callerCpu = chat_bench_current_cpu()
    let threadCpuEnd = chat_bench_thread_cpu_ns()
    let processCpuEnd = chat_bench_process_cpu_ns()
    let totalsEnd = sandboxCounters { chat_bench_sandbox_totals($0) }
    let calls = sandboxCounters { chat_bench_sandbox_calls($0) }
    return Measured(
        outcome: outcome,
        startedNanos: started,
        wallNanos: ended - started,
        threadCpuNanos: threadCpuEnd - threadCpu,
        processCpuNanos: processCpuEnd - processCpu,
        workerCpuNanos: totalsEnd[3] - totals[3],
        instanceNanos: totalsEnd[1] - totals[1] + totalsEnd[2] - totals[2],
        cpu: calls[0] > 0 ? calls[3] : Int64(callerCpu),
        misplacedCalls: calls[1]
    )
}

private func perform(_ work: () throws -> ExperimentOutcome) -> ExperimentOutcome {
    autoreleasepool { () -> ExperimentOutcome in
        do {
            return try work()
        } catch {
            return .failed("\(error)")
        }
    }
}

private func repeatOperations(_ work: () throws -> ExperimentOutcome, from start: Int64, for nanos: Int64) -> (operations: Int, failure: String?) {
    var operations = 0
    var failure: String?
    repeat {
        let outcome = perform(work)
        operations += 1
        if failure == nil, case let .failed(reason) = outcome { failure = reason }
    } while experimentNanos() - start < nanos
    return (operations, failure)
}

private func energySince(_ start: Int64) -> Int64? {
    let end = chat_bench_energy_nj()
    return start >= 0 && end >= 0 ? end - start : nil
}

private func sandboxCounters(_ read: (UnsafeMutablePointer<Int64>?) -> Void) -> [Int64] {
    var counters = [Int64](repeating: 0, count: 4)
    counters.withUnsafeMutableBufferPointer { read($0.baseAddress) }
    return counters
}

private func sandboxOpen(_ source: ExperimentSource, _ origin: Int32, _ box: (width: Int, height: Int), _ info: inout chat_image_info) -> UnsafeMutableRawPointer? {
    var cSource = source.input.cString(using: .utf8)!
    guard let cryptoArgs = source.cryptoArgs else { return chat_image_open(&cSource, nil, nil, origin, Int32(box.width), Int32(box.height), &info) }
    var cKey = cryptoArgs.fileKey.cString(using: .utf8)!
    var cNonce = cryptoArgs.fileNonce.cString(using: .utf8)!
    return chat_image_open(&cSource, &cKey, &cNonce, origin, Int32(box.width), Int32(box.height), &info)
}

private func sandboxFrames(_ image: UnsafeMutableRawPointer, _ info: chat_image_info, frames: Int) -> ExperimentOutcome {
    let width = Int(info.width)
    let height = Int(info.height)
    let rowBytes = alignedRowBytes(width)
    let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: rowBytes * height)
    defer { pixels.deallocate() }
    var due = experimentNanos()
    for _ in 0..<frames {
        waitUntil(due)
        let duration = chat_image_next_frame(image, pixels, Int32(rowBytes), Int32(height), 1)
        if duration < 0 { return .failed("chat_image_next_frame returned \(duration)") }
        due += sandboxFrameDuration(duration) * 1_000_000
    }
    return .shown(width: width, height: height, bytes: width * height * 4 * frames)
}

private func sandboxFrameDuration(_ declaredMs: Int32) -> Int64 {
    declaredMs <= 10 ? 100 : Int64(max(declaredMs, 20))
}

private func alignedRowBytes(_ width: Int) -> Int {
    (width * 4 + ROW_ALIGNMENT - 1) / ROW_ALIGNMENT * ROW_ALIGNMENT
}

private func experimentNanos() -> Int64 {
    Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW))
}

private func waitUntil(_ deadline: Int64) {
    let remaining = deadline - experimentNanos()
    if remaining > 0 { Thread.sleep(forTimeInterval: Double(remaining) / 1e9) }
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

private func masterLoadedImage(_ source: ExperimentSource, _ maximumFramesPerSecond: Int) throws -> MasterLoadedImage? {
    let data = try getFileData(source.file, source.cryptoArgs)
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
    guard let loaded = try masterLoadedImage(source, maximumFramesPerSecond) else { return .failed("getLoadedImage returned no picture") }
    guard case let .gif(_, gif) = loaded else { return masterShown(loaded.image) }
    guard gif.imageCount >= 1, let first = CGImageSourceCreateImageAtIndex(gif.source, 0, nil) else { return .failed("setGifImage made no first frame") }
    guard let context = decodedContext(first) else { return .failed("no bitmap context for the frames") }
    let frame = { (order: Int) in CGImageSourceCreateImageAtIndex(gif.source, order, nil).map { UIImage(cgImage: $0) } }
    let show = { (image: UIImage) in
        if let cgImage = image.cgImage { context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)) }
    }
    show(UIImage(cgImage: first))
    let cached = gif.imageSize <= SWIFTY_GIF_MEMORY_LIMIT_MB ? gif.displayOrder.map(frame) : nil
    let started = experimentNanos()
    for (entry, order) in gif.displayOrder.enumerated() {
        waitUntil(started + Int64(entry) * gif.entryNanos)
        let image = if let cached { cached[entry] } else { frame(order) }
        if let image { show(image) }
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
    let entryNanos: Int64
    let imageSize: Int

    static func parse(_ data: Data, _ maximumFramesPerSecond: Int) throws -> SwiftyGifTimeline? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let (imageCount, displayOrder, entryNanos) = frameDelay(try delayTimes(source), maximumFramesPerSecond)
        let imageSize = CGImageSourceCreateImageAtIndex(source, 0, nil).map { first in
            let size = UIImage(cgImage: first).size
            return Int(size.height * size.width * 4) * imageCount / 1_000_000
        }
        return SwiftyGifTimeline(source: source, imageCount: imageCount, displayOrder: displayOrder, entryNanos: entryNanos, imageSize: imageSize ?? 0)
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

    private static func frameDelay(_ frameDelays: [Float], _ maximumFramesPerSecond: Int) -> (imageCount: Int, displayOrder: [Int], entryNanos: Int64) {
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
                return (imageCount, displayOrder, Int64(Double(delayTime) * 1e9))
            }
        }
        return (0, [], 0)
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
}

private struct SandboxPlacement: Decodable {
    let status: Int
    let misplaced: Int
    let caller: ThreadQoS
    let worker: ThreadQoS?

    struct ThreadQoS: Decodable {
        let qos: Int?
    }

    var workerTookQoS: Bool {
        status == 0 && misplaced == 0 && caller.qos != nil && worker?.qos == caller.qos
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

private enum BlockPurpose: String {
    case timed
    case energy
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
    private(set) var count = 0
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
        count >= 2 && studentT975(count - 1) * (squares / Double(count - 1) / Double(count)).squareRoot() <= PRECISION * mean
    }
}

private func studentT975(_ degreesOfFreedom: Int) -> Double {
    if degreesOfFreedom == 1 { return 12.706204736174698 }
    if degreesOfFreedom == 2 { return 4.302652729749464 }
    let z: Double = 1.959963984540054
    func term(_ coefficients: [Double], _ divisor: Double) -> Double {
        z * coefficients.reduce(0) { $0 * z * z + $1 } / divisor
    }
    let g1 = term([1, 1], 4)
    let g2 = term([5, 16, 3], 96)
    let g3 = term([3, 19, 17, -15], 384)
    let g4 = term([79, 776, 1482, -1920, -945], 92160)
    let n = Double(degreesOfFreedom)
    return z + g1 / n + g2 / (n * n) + g3 / (n * n * n) + g4 / (n * n * n * n)
}

private struct Measured {
    let outcome: ExperimentOutcome
    let startedNanos: Int64
    let wallNanos: Int64
    let threadCpuNanos: Int64
    let processCpuNanos: Int64
    let workerCpuNanos: Int64
    let instanceNanos: Int64
    let cpu: Int64
    let misplacedCalls: Int64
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
    private var controller: chat_ctrl?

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

    func encrypted(_ name: String) throws -> ExperimentSource {
        let plain = try source(name)
        let file = directory.appendingPathComponent("\(plain.file.lastPathComponent).encrypted")
        let keyFile = file.appendingPathExtension("json")
        if !FileManager.default.fileExists(atPath: keyFile.path) {
            let cryptoArgs = try encryptCryptoFile(fromPath: plain.file.path, toPath: file.path, ctrl: temporaryController())
            try JSONEncoder().encode(cryptoArgs).write(to: keyFile, options: .atomic)
            generated.append(file.lastPathComponent)
        }
        let cryptoArgs = try JSONDecoder().decode(CryptoFileArgs.self, from: Data(contentsOf: keyFile))
        return ExperimentSource(name: name, format: plain.format, width: plain.width, height: plain.height, frames: plain.frames, file: file, input: file.path, cryptoArgs: cryptoArgs)
    }

    private func temporaryController() throws -> chat_ctrl {
        if let controller { return controller }
        let database = directory.deletingLastPathComponent().appendingPathComponent(EXPERIMENT_DATABASE_DIR, isDirectory: true)
        try? FileManager.default.removeItem(at: database)
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        let (result, created) = chatInitTemporaryDatabase(url: database.appendingPathComponent("simplex_v1"), backgroundMode: true)
        guard result == .ok, let created else { throw ExperimentError("no chat controller with a temporary database: \(result)") }
        controller = created
        return created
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

private func threadScheduling() -> String {
    var qos = QOS_CLASS_UNSPECIFIED
    var relativePriority: Int32 = 0
    pthread_get_qos_class_np(pthread_self(), &qos, &relativePriority)
    return String(format: "qos 0x%x, relative priority %d", qos.rawValue, relativePriority)
}

private func rtsOptions() -> String {
    var count: Int32 = 0
    var arguments: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    getFullProgArgv(&count, &arguments)
    return (0..<Int(count)).compactMap { arguments?[$0].map { String(cString: $0) } }.joined(separator: " ")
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

private func fileLength(_ file: URL) throws -> Int64 {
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
