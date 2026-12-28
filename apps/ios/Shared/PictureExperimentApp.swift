#if PICTURE_BENCH
import Network
import SimpleXChat
import SwiftUI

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

private func launchArgument(_ name: String) -> String? {
    let arguments = ProcessInfo.processInfo.arguments
    guard let i = arguments.firstIndex(of: "-experiment-\(name)"), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}

private final class ExperimentStream {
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
#endif
