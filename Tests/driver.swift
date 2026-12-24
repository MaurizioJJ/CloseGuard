// Clicks like a person and checks what CloseGuard does. Usage: driver <Target.app> <CloseGuard pid> <vdisplay> [test name]
import Cocoa

if CommandLine.arguments.last == "announce" { // what System Settings does after a permission change
    DistributedNotificationCenter.default().postNotificationName(.init("com.apple.accessibility.api"), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}
let targetApp = CommandLine.arguments[1], guardPid = Int(CommandLine.arguments[2])!, vdisplay = CommandLine.arguments[3]
let only = CommandLine.arguments.dropFirst(4).first
let stateFile = NSTemporaryDirectory() + "target.json"
var failures = 0

func sh(_ path: String, _ args: [String]) -> Process {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args; try! p.run(); return p
}
func state() -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: stateFile)))) as? [String: Any] ?? [:]
}
func open() -> Int { state()["open"] as? Int ?? -1 }
func point(_ key: String, _ i: Int = 0) -> CGPoint {
    let p = (state()[key] as? [[Double]])?[i] ?? []
    return p.count == 2 ? CGPoint(x: p[0], y: p[1]) : .zero
}
@discardableResult func wait(_ s: Double = 5, _ ok: () -> Bool) -> Bool {
    let end = Date() + s
    while Date() < end { if ok() { return true }; usleep(50_000) }
    return ok()
}
func post(_ t: CGEventType, _ p: CGPoint, _ flags: CGEventFlags = []) {
    let e = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
    e.flags = flags; e.setIntegerValueField(.mouseEventClickState, value: 1); e.post(tap: .cghidEventTap); usleep(60_000)
}
func click(_ p: CGPoint, _ flags: CGEventFlags = [], up: CGPoint? = nil) {
    post(.mouseMoved, p); post(.leftMouseDown, p, flags)
    if let up { post(.leftMouseDragged, up); post(.leftMouseUp, up, flags) } else { post(.leftMouseUp, p, flags) }
}
func key(_ code: CGKeyCode) { for d in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: d)!.post(tap: .cghidEventTap); usleep(60_000) } }
let enter: CGKeyCode = 36, escape: CGKeyCode = 53

struct Win { let pid: Int, layer: Int, bounds: CGRect }
func onScreen() -> [Win] { // front to back, only the desktops now visible
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]).map {
        Win(pid: $0["kCGWindowOwnerPID"] as! Int, layer: $0["kCGWindowLayer"] as! Int,
            bounds: CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! CFDictionary)!) }
}
func questions() -> [Win] { onScreen().filter { $0.pid == guardPid && $0.layer < 25 && (60..<330).contains($0.bounds.height) } } // 25 = menu bar icon; the settings window is taller
func asked(_ s: Double = 3) -> Bool { wait(s) { !questions().isEmpty } }

// By keyboard, or with the mouse if the keyboard does not reach the question (that has its own test).
func answer(_ code: CGKeyCode) {
    key(code); if wait(1, { questions().isEmpty }) { return }
    guard let q = questions().first?.bounds else { return }
    click(CGPoint(x: q.minX + q.width * (code == enter ? 0.73 : 0.27), y: q.minY + q.height * 0.84)); usleep(500_000)
}
func clear() { for _ in 0..<5 where !questions().isEmpty { answer(escape) } } // left over from a failed test

func test(_ name: String, _ args: [String] = [], before: () -> Void = {}, _ body: () -> String?) {
    if let only, only != name { return }
    clear(); before()
    try? FileManager.default.removeItem(atPath: stateFile)
    _ = sh("/usr/bin/open", ["-n", targetApp, "--args", "state=" + stateFile] + args)
    var why: String? = "the test app did not start"
    if wait(15, { open() > 0 }) { sleep(1); why = body() }
    print(why == nil ? "PASS  \(name)" : "FAIL  \(name): \(why!)"); fflush(stdout)
    if why != nil {
        failures += 1
        sh("/usr/sbin/screencapture", ["-x", "shots/\(name.replacingOccurrences(of: " ", with: "-")).png"]).waitUntilExit()
    }
    if let pid = state()["pid"] as? Int { kill(pid_t(pid), SIGKILL) }
    clear()
}

test("close after asking") {
    click(point("close"))
    guard asked() else { return "no question" }
    guard open() == 1 else { return "the window closed before the answer" }
    answer(enter)
    return wait { open() == 0 } ? nil : "Close did not close the window"
}
test("cancel keeps the window") {
    click(point("close")); guard asked() else { return "no question" }
    answer(escape); sleep(1)
    return open() == 1 && questions().isEmpty ? nil : "window or question state is wrong"
}
test("question takes the keyboard") {
    click(point("close")); guard asked() else { return "no question" }
    sleep(1); key(escape)
    return wait(2) { questions().isEmpty } && open() == 1 ? nil : "Escape went to another app"
}
test("question is in front") {
    click(point("close")); guard asked() else { return "no question" }
    sleep(1)
    let front = onScreen().first { $0.layer < 20 && $0.bounds.height > 60 } // 20 = Dock
    return front?.pid == guardPid ? nil : "another window covers the question"
}
test("moving off the button cancels") {
    let p = point("close"); click(p, up: CGPoint(x: p.x + 200, y: p.y + 120))
    return !asked(1.5) && open() == 1 ? nil : "it asked anyway"
}
test("one question at a time") {
    click(point("close")); guard asked() else { return "no question" }
    click(point("close")); sleep(1)
    guard questions().count == 1 else { return "\(questions().count) questions" }
    answer(escape); sleep(1)
    return questions().isEmpty ? nil : "a second question was waiting"
}
test("second click asks about that window", ["windows=2"]) {
    click(point("close", 1)); guard asked() else { return "no question" }
    click(point("close", 0)); sleep(1); answer(enter)
    guard wait(5, { open() == 1 }) else { return "\(open()) windows open instead of 1" }
    return (state()["visible"] as? [Bool]) == [false, true] ? nil : "the wrong window closed"
}
test("option click closes all", ["windows=3"]) {
    click(point("close", 2), .maskAlternate); guard asked() else { return "no question" }
    answer(enter)
    return wait { open() == 0 } ? nil : "\(open()) of 3 windows stayed open"
}
test("other clicks pass") {
    for _ in 0..<5 { click(point("plain")) }
    let d = (state()["delays"] as? [Double] ?? []).sorted()
    guard wait(3, { state()["clicks"] as? Int == 5 }) else { return "\(state()["clicks"] ?? 0) of 5 clicks arrived" }
    print("      click delay, middle of 5: \(d.isEmpty ? "?" : String(format: "%.1f ms", d[d.count / 2]))")
    return nil
}
// The settings window is open on the first desktop: macOS likes to jump to it when CloseGuard asks.
let openSettings = { _ = sh("/usr/bin/open", [NSRunningApplication(processIdentifier: pid_t(guardPid))!.bundleURL!.path]); sleep(2) }
test("same desktop, full screen", ["fullscreen"], before: openSettings) {
    guard wait(10, { state()["fullscreen"] as? Bool == true }) else { return "the test app did not go full screen" }
    sleep(2)
    let pid = state()["pid"] as? Int
    guard onScreen().contains(where: { $0.pid == pid && $0.layer == 0 }) else { return "TEST PROBLEM: the test app is not on this desktop" }
    click(point("fake")); guard asked() else { return "no question on the desktop of the window" }
    sleep(2)
    return !questions().isEmpty && onScreen().contains { $0.pid == pid && $0.layer == 0 } ? nil : "macOS jumped to another desktop"
}
test("mouse answer works, same desktop", ["fullscreen"], before: openSettings) {
    guard wait(10, { state()["fullscreen"] as? Bool == true }) else { return "the test app did not go full screen" }
    sleep(2)
    let pid = state()["pid"] as? Int
    guard onScreen().contains(where: { $0.pid == pid && $0.layer == 0 }) else { return "TEST PROBLEM: the test app is not on this desktop" }
    for i in 1...5 {
        click(point("fake")); guard asked() else { return "no question, round \(i)" }
        sleep(1) // it opens with a small movement: aim when it is still
        let q = questions()[0].bounds; click(CGPoint(x: q.minX + q.width * 0.27, y: q.minY + q.height * 0.84))
        guard wait(3, { questions().isEmpty }) else { return "the click on Cancel had no effect, round \(i)" }
        guard onScreen().contains(where: { $0.pid == pid && $0.layer == 0 }) else { return "macOS jumped to another desktop, round \(i)" }
    }
    return nil
}
let display = sh(vdisplay, []); sleep(4)
test("same desktop, second display", ["screen=1"]) {
    guard state()["screens"] as? Int == 2 else { return "SKIPPED, no second display here" }
    let p = point("close"); click(p); guard asked() else { return "no question" }
    sleep(1)
    var id = CGDirectDisplayID(), n: UInt32 = 0; CGGetDisplaysWithPoint(p, 1, &id, &n)
    let q = questions().first!.bounds
    return CGDisplayBounds(id).contains(q) ? nil : "question at \(q), window's display is \(CGDisplayBounds(id))"
}
display.terminate()
print("\(failures) failed"); exit(failures == 0 ? 0 : 1)
