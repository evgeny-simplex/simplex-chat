import UIKit
import XCTest

final class ShareMemoryTests: XCTestCase {
    private let app = XCUIApplication()
    private let pictures = ["baseline-48mp.jpg", "noise-20mb.png", "uncompressed-24mp.tiff"]
    private let started = Date()
    private let shareSeconds: TimeInterval = 150
    private let testSeconds: TimeInterval = 1500

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testSharedPicturesAndMemoryLimit() throws {
        app.launch()
        report("device", device())
        XCTAssertTrue(app.staticTexts["measure-result"].waitForExistence(timeout: 60))
        share(app.buttons["measure-setup"], "setup")
        openSessions()
        for picture in pictures {
            share(app.buttons["measure-\(picture)"], picture)
        }
    }

    private func openSessions() {
        closeShareSheet()
        let trigger = app.buttons["measure-sessions"]
        guard trigger.waitForExistence(timeout: 30) else {
            report("sessions", "outcome: no button")
            return
        }
        let start = Date()
        trigger.tap()
        var result = ""
        while Date().timeIntervalSince(start) < 120 && !result.hasPrefix("sessions:") {
            sleep(1)
            result = screen().texts["measure-result"] ?? result
        }
        report("sessions", String(format: "outcome after %.1f s: ", Date().timeIntervalSince(start)) + (result.hasPrefix("sessions:") ? "reported" : "no report"))
        result.split(separator: "\n").forEach { report("sessions", "host: \($0)") }
    }

    @discardableResult
    private func share(_ trigger: XCUIElement, _ name: String) -> String {
        guard Date().timeIntervalSince(started) < testSeconds else {
            report(name, "outcome: not shared, the test ran \(Int(testSeconds)) s")
            return ""
        }
        closeShareSheet()
        sleep(3)
        guard trigger.waitForExistence(timeout: 30) else {
            report(name, "outcome: no button")
            return ""
        }
        let start = Date()
        trigger.tap()
        guard let target = shareTarget() else {
            report(name, "outcome: SimpleX not found in the share sheet")
            app.debugDescription.prefix(40000).split(separator: "\n").forEach { report(name, "tree: \($0)") }
            return ""
        }
        report(name, "share target: \(target.elementType.rawValue) \(target.label)")
        target.tap()
        var measured = ""
        var alerts: [String] = []
        var sendTapped = false
        var result = ""
        while Date().timeIntervalSince(start) < shareSeconds {
            let shown = screen()
            result = shown.texts["measure-result"] ?? result
            if result.hasPrefix("completed") { break }
            let latest = shown.texts["sx-measure"] ?? ""
            if !latest.isEmpty && latest != measured {
                measured = latest
                report(name, String(format: "%.1f s: ", Date().timeIntervalSince(start)) + (latest.split(separator: "\n").last.map(String.init) ?? ""))
            }
            if let alert = shown.alert {
                alerts.append(alert)
                report(name, "alert: \(alert)")
                app.alerts.firstMatch.buttons.firstMatch.tap()
            }
            if !sendTapped && measured.contains("content ready") {
                sendTapped = sendToPrivateNotes(name)
            }
        }
        let seconds = String(format: "%.1f", Date().timeIntervalSince(start))
        report(name, "outcome after \(seconds) s: \(outcome(result, measured, alerts, sendTapped))")
        measured.split(separator: "\n").forEach { report(name, "extension: \($0)") }
        result.split(separator: "\n").forEach { report(name, "host: \($0)") }
        let attachment = XCTAttachment(string: "\(name)\n\(measured)\n\n\(result)")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return measured
    }

    private func outcome(_ result: String, _ measured: String, _ alerts: [String], _ sendTapped: Bool) -> String {
        if !alerts.isEmpty { return "refused with alert \(alerts.joined(separator: "; "))" }
        if !result.hasPrefix("completed") { return "no completion within \(Int(shareSeconds)) s" }
        if !result.hasPrefix("completed true") { return "extension ended: \(result)" }
        if sendTapped { return "sent" }
        if measured.contains("\nprobe ") { return "probe stopped without termination" }
        return "completed without a send"
    }

    private func sendToPrivateNotes(_ name: String) -> Bool {
        let notes = app.staticTexts["Private notes"]
        guard notes.waitForExistence(timeout: 20) else {
            report(name, "Private notes not found")
            return false
        }
        notes.tap()
        let send = app.buttons["sx-send"]
        let deadline = Date().addingTimeInterval(10)
        while !(send.exists && send.isEnabled) && Date() < deadline {
            usleep(200_000)
        }
        guard send.exists && send.isEnabled else {
            report(name, "send button not enabled")
            return false
        }
        send.tap()
        report(name, "send tapped")
        return true
    }

    private func shareTarget() -> XCUIElement? {
        let simplex = NSPredicate(format: "label ==[c] 'SimpleX' OR label ==[c] 'SimpleX SE'")
        let start = Date()
        var moreTapped = false
        while Date().timeIntervalSince(start) < 40 {
            let found = app.descendants(matching: .any).matching(simplex).allElementsBoundByIndex
            if let target = found.first(where: { $0.elementType == .cell || $0.elementType == .button }) ?? found.first {
                return target
            }
            if !moreTapped && Date().timeIntervalSince(start) > 15,
               let more = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'More'")).allElementsBoundByIndex.first {
                more.tap()
                moreTapped = true
            }
            usleep(500_000)
        }
        return nil
    }

    private func closeShareSheet() {
        if let close = app.buttons.matching(NSPredicate(format: "label ==[c] 'Close'")).allElementsBoundByIndex.first {
            close.tap()
            usleep(1_000_000)
        }
    }

    private func screen() -> (texts: [String: String], alert: String?) {
        guard let root = try? app.snapshot() else { return ([:], nil) }
        var texts: [String: String] = [:]
        var alert: String?
        var pending = [root]
        while let element = pending.popLast() {
            if !element.identifier.isEmpty { texts[element.identifier] = element.label }
            if element.elementType == .alert && alert == nil { alert = staticTexts(element).joined(separator: " / ") }
            pending += element.children
        }
        return (texts, alert)
    }

    private func staticTexts(_ element: XCUIElementSnapshot) -> [String] {
        (element.elementType == .staticText ? [element.label] : []) + element.children.flatMap(staticTexts)
    }

    private func device() -> String {
        var name = utsname()
        uname(&name)
        let machine = withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(machine), \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    private func report(_ name: String, _ text: String) {
        print("SXMEASURE [\(name)] \(text)")
    }
}
