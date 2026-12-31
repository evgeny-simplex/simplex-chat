import AppKit
import CoreGraphics
import Foundation

func fail(_ text: String) -> Never {
  FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
  exit(2)
}

func post(_ event: CGEvent?) {
  guard let event else { fail("no event") }
  event.post(tap: .cghidEventTap)
}

func mouse(_ type: CGEventType, _ at: CGPoint, clicks: Int64 = 1) {
  let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
  event?.setIntegerValueField(.mouseEventClickState, value: clicks)
  post(event)
}

func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
  for down in [true, false] {
    let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
    event?.flags = flags
    post(event)
  }
}

let args = CommandLine.arguments
func number(_ i: Int) -> Double {
  guard args.count > i, let value = Double(args[i]) else { fail("\(args.first ?? "rminput") \(args.dropFirst().joined(separator: " ")): no number at \(i)") }
  return value
}

switch args.count > 1 ? args[1] : "" {
case "access":
  print("postEvent=\(CGPreflightPostEventAccess()) screenCapture=\(CGPreflightScreenCaptureAccess())")
case "screen":
  guard let screen = NSScreen.main else { fail("no screen") }
  print(Int(screen.frame.width), Int(screen.frame.height), screen.backingScaleFactor)
case "window":
  let owner = args.count > 2 ? args[2] : "SimpleX"
  let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
  let bounds = windows.compactMap { info -> CGRect? in
    guard (info[kCGWindowOwnerName as String] as? String) == owner, (info[kCGWindowLayer as String] as? Int) == 0,
          let dict = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
    return CGRect(dictionaryRepresentation: dict as CFDictionary)
  }
  guard let largest = bounds.max(by: { $0.width * $0.height < $1.width * $1.height }) else { exit(1) }
  print(Int(largest.minX), Int(largest.minY), Int(largest.width), Int(largest.height))
case "move":
  mouse(.mouseMoved, CGPoint(x: number(2), y: number(3)), clicks: 0)
case "click":
  let at = CGPoint(x: number(2), y: number(3))
  mouse(.leftMouseDown, at)
  Thread.sleep(forTimeInterval: args.count > 4 ? number(4) / 1000 : 0.08)
  mouse(.leftMouseUp, at)
case "scroll":
  let at = CGPoint(x: number(2), y: number(3))
  mouse(.mouseMoved, at, clicks: 0)
  post(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(number(4)), wheel2: 0, wheel3: 0))
case "key":
  let names: [String: CGKeyCode] = ["escape": 53, "return": 36, "v": 9, "a": 0, "tab": 48]
  guard args.count > 2, let code = names[args[2]] else { fail("key: one of \(names.keys.sorted())") }
  key(code, args.count > 3 && args[3] == "cmd" ? .maskCommand : [])
case "type":
  guard args.count > 2 else { fail("type: no text") }
  for unit in args[2].utf16 {
    var char = unit
    for down in [true, false] {
      let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
      event?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &char)
      post(event)
    }
    Thread.sleep(forTimeInterval: 0.03)
  }
default:
  fail("usage: rminput access | screen | window [owner] | move x y | click x y [hold ms] | scroll x y lines | key name [cmd] | type text")
}
