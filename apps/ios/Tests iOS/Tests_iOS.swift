import UIKit
import XCTest

final class AddressSpaceTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testAddressSpace() throws {
        app.launch()
        report("device: \(device())")
        let appResult = app.staticTexts["measure-app"]
        XCTAssertTrue(appResult.waitForExistence(timeout: 60), "the app shows no measurement")
        report(appResult.label)
        let share = app.buttons["measure-share"]
        XCTAssertTrue(share.waitForExistence(timeout: 30), "the app shows no share button")
        share.tap()
        guard let target = shareTarget() else {
            report("extension: SimpleX not found in the share sheet")
            app.debugDescription.split(separator: "\n").prefix(400).forEach { report("tree: \($0)") }
            XCTFail("SimpleX not found in the share sheet")
            return
        }
        report("share target: \(target.elementType.rawValue) \(target.label)")
        target.tap()
        let start = Date()
        var measured = ""
        while Date().timeIntervalSince(start) < 60 && measured.isEmpty {
            measured = screen()["sx-measure"] ?? ""
            if measured.isEmpty { usleep(500_000) }
        }
        if measured.isEmpty {
            report("extension: no measurement shown within 60 s")
            app.debugDescription.split(separator: "\n").prefix(400).forEach { report("tree: \($0)") }
            XCTFail("the extension shows no measurement")
        } else {
            report(measured)
        }
        let attachment = XCTAttachment(string: "\(appResult.label)\n\(measured)")
        attachment.name = "address-space"
        attachment.lifetime = .keepAlways
        add(attachment)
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

    private func screen() -> [String: String] {
        guard let root = try? app.snapshot() else { return [:] }
        var texts: [String: String] = [:]
        var pending = [root]
        while let element = pending.popLast() {
            if !element.identifier.isEmpty { texts[element.identifier] = element.label }
            pending += element.children
        }
        return texts
    }

    private func device() -> String {
        var name = utsname()
        uname(&name)
        let machine = withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(machine), \(UIDevice.current.systemName) \(UIDevice.current.systemVersion), physical memory \(ProcessInfo.processInfo.physicalMemory >> 20) MiB"
    }

    private func report(_ text: String) {
        print("SXMEASURE \(text)")
    }
}
