import AppKit

let record = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/rmcheck.log"

final class Check: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
  var window: NSWindow!
  let label = NSTextField(labelWithString: "Screen capture check")
  let field = NSTextField(string: "")

  func applicationDidFinishLaunching(_ notification: Notification) {
    window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 640, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Read more check"
    label.font = .systemFont(ofSize: 28)
    label.frame = NSRect(x: 40, y: 300, width: 560, height: 44)
    field.font = .systemFont(ofSize: 28)
    field.frame = NSRect(x: 40, y: 200, width: 560, height: 44)
    field.delegate = self
    let button = NSButton(title: "Press here", target: self, action: #selector(pressed))
    button.font = .systemFont(ofSize: 28)
    button.frame = NSRect(x: 40, y: 60, width: 320, height: 90)
    window.contentView?.addSubview(label)
    window.contentView?.addSubview(field)
    window.contentView?.addSubview(button)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  @objc func pressed() {
    label.stringValue = "Button pressed"
    append("pressed")
  }

  func controlTextDidChange(_ notification: Notification) {
    append("typed \(field.stringValue)")
  }

  func append(_ line: String) {
    let handle = FileHandle(forWritingAtPath: record) ?? {
      FileManager.default.createFile(atPath: record, contents: nil)
      return FileHandle(forWritingAtPath: record)!
    }()
    handle.seekToEndOfFile()
    handle.write((line + "\n").data(using: .utf8)!)
    handle.closeFile()
  }
}

let app = NSApplication.shared
let check = Check()
app.delegate = check
app.setActivationPolicy(.regular)
app.run()
