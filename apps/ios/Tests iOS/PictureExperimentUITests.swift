import Network
import XCTest

final class PictureExperimentUITests: XCTestCase {
    func testPictureExperiment() throws {
        let environment = ProcessInfo.processInfo.environment
        func value(_ name: String) -> String? {
            environment["PICTURE_EXPERIMENT_\(name.uppercased())"].flatMap { $0.isEmpty ? nil : $0 }
        }
        let memory = value("memory")?.components(separatedBy: ",").filter { !$0.isEmpty } ?? []
        let operations = value("operations")
        try XCTSkipIf(operations == nil && memory.isEmpty, "neither PICTURE_EXPERIMENT_OPERATIONS nor PICTURE_EXPERIMENT_MEMORY is set")
        let deadline = Date().addingTimeInterval((value("minutes").flatMap { Double($0) } ?? 170) * 60)
        var launches: [(String, [String: String?])] = []
        if let operations {
            let arguments: [String: String?] = ["operations": operations, "conditions": value("conditions"), "seed": value("seed"), "repeat": value("repeat"), "deadline": value("deadline"), "encrypted": value("encrypted")]
            launches.append(("picture-experiment.tsv", arguments))
        }
        for (i, measurement) in memory.enumerated() {
            launches.append(("picture-experiment-memory-\(i + 1).tsv", ["memory": measurement, "encrypted": value("encrypted")]))
        }
        for (name, arguments) in launches {
            guard Date() < deadline else {
                XCTFail("\(name): not run, the time of PICTURE_EXPERIMENT_MINUTES has passed")
                continue
            }
            try run(name, arguments.compactMapValues { $0 }, deadline)
        }
    }

    private func run(_ name: String, _ arguments: [String: String], _ deadline: Date) throws {
        let listener = ExperimentListener()
        let port = try listener.start()
        let app = XCUIApplication()
        app.launchArguments = arguments.sorted { $0.key < $1.key }.flatMap { ["-experiment-\($0.key)", $0.value] }
            + ["-experiment-out", name, "-experiment-stream", "\(port)"]
        app.launch()
        guard listener.startExperiment(timeout: 120) else {
            XCTFail("\(name): the app did not connect to the UI test")
            _ = listener.stop()
            app.terminate()
            return
        }
        let waited = XCTWaiter.wait(for: [listener.ended], timeout: max(1, deadline.timeIntervalSinceNow))
        let records = listener.stop()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data(records.map { $0 + "\n" }.joined().utf8).write(to: file)
        let attachment = XCTAttachment(contentsOfFile: file)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(waited, .completed, "\(name): the results did not end before the time of PICTURE_EXPERIMENT_MINUTES")
        XCTAssertTrue(records.last?.hasPrefix("END\t") == true, "\(name): the results end without END: \(records.last ?? "no lines")")
        app.terminate()
    }
}

private final class ExperimentListener {
    let ended = XCTestExpectation(description: "the experiment's END line or the end of its stream")
    private let queue = DispatchQueue(label: "experiment-listener")
    private let connected = DispatchSemaphore(value: 0)
    private var listener: NWListener?
    private var connection: NWConnection?
    private var buffer = Data()
    private var records: [String] = []
    private var finished = false

    func start() throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [self] connection in
            guard self.connection == nil else {
                connection.cancel()
                return
            }
            self.connection = connection
            connection.start(queue: queue)
            receive(connection)
            connected.signal()
        }
        self.listener = listener
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 30) == .success, let port = listener.port?.rawValue else {
            throw NSError(domain: "PictureExperimentUITests", code: 1, userInfo: [NSLocalizedDescriptionKey: "the listener on the loopback interface is not ready"])
        }
        return port
    }

    func startExperiment(timeout: TimeInterval) -> Bool {
        guard connected.wait(timeout: .now() + timeout) == .success, let established = queue.sync(execute: { connection }) else { return false }
        established.send(content: Data("start\n".utf8), completion: .contentProcessed { _ in })
        return true
    }

    func stop() -> [String] {
        queue.sync {
            connection?.cancel()
            listener?.cancel()
            return records
        }
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, complete, error in
            if let data { buffer.append(data) }
            printLines()
            if complete || error != nil {
                finish()
            } else {
                receive(connection)
            }
        }
    }

    private func printLines() {
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            print(line)
            let record = line.hasPrefix("EXPERIMENT ") ? String(line.dropFirst("EXPERIMENT ".count)) : line
            records.append(record)
            if record.hasPrefix("END\t") { finish() }
        }
    }

    private func finish() {
        if finished { return }
        finished = true
        ended.fulfill()
    }
}
