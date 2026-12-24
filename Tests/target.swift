// Test app: real windows whose state the driver reads from a JSON file.
// Arguments: windows=N, screen=N, fullscreen, replace=<seconds>, state=<file>
import Cocoa

func arg(_ k: String) -> String? {
    CommandLine.arguments.first { $0 == k || $0.hasPrefix(k + "=") }.map { String($0.dropFirst(k.count + 1)) }
}
final class FakeClose: NSButton { // a full-screen window has no visible close button: this one says it is one
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .closeButton }
}
let app = NSApplication.shared
var windows: [NSWindow] = [], clicks = 0, delays: [Double] = []

final class Target: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        for i in 0..<Int(arg("windows") ?? "1")! { windows.append(make(i)) }
        app.activate(ignoringOtherApps: true)
        if arg("fullscreen") != nil { windows[0].collectionBehavior = .fullScreenPrimary; windows[0].toggleFullScreen(nil) }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
            delays.append((ProcessInfo.processInfo.systemUptime - e.timestamp) * 1000); return e
        }
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in self.save() }
        if let s = arg("replace").flatMap(Double.init) {
            Timer.scheduledTimer(withTimeInterval: s, repeats: false) { _ in windows[0].close(); windows[0] = self.make(0) }
        }
    }
    func make(_ i: Int) -> NSWindow {
        let screens = NSScreen.screens, f = screens[min(Int(arg("screen") ?? "0")!, screens.count - 1)].visibleFrame
        let w = NSWindow(contentRect: NSRect(x: f.minX + 40 + CGFloat(i) * 150, y: f.maxY - 330 - CGFloat(i) * 60, width: 420, height: 240),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = "Window \(i)"
        let plain = NSButton(title: "Plain", target: self, action: #selector(hit)), close = FakeClose(title: "x", target: self, action: #selector(shut))
        plain.frame = NSRect(x: 150, y: 80, width: 120, height: 40); close.frame = NSRect(x: 20, y: 190, width: 40, height: 30)
        close.autoresizingMask = .minYMargin
        plain.identifier = .init("plain"); close.identifier = .init("fake")
        w.contentView!.addSubview(plain); w.contentView!.addSubview(close)
        w.makeKeyAndOrderFront(nil)
        return w
    }
    @objc func hit() { clicks += 1 }
    @objc func shut(_ b: NSButton) { b.window?.close() }
    func center(_ v: NSView?) -> [Double] {
        guard let v, let w = v.window else { return [] }
        let r = w.convertToScreen(v.convert(v.bounds, to: nil))
        return [r.midX, NSScreen.screens[0].frame.maxY - r.midY]
    }
    func save() {
        let s: [String: Any] = ["pid": Int(getpid()), "clicks": clicks, "delays": delays, "screens": NSScreen.screens.count,
            "open": windows.filter(\.isVisible).count, "visible": windows.map(\.isVisible), "fullscreen": windows.contains { $0.styleMask.contains(.fullScreen) },
            "close": windows.map { center($0.standardWindowButton(.closeButton)) },
            "plain": windows.map { w in center(w.contentView!.subviews.first { $0.identifier?.rawValue == "plain" }) },
            "fake": windows.map { w in center(w.contentView!.subviews.first { $0.identifier?.rawValue == "fake" }) }]
        try? JSONSerialization.data(withJSONObject: s).write(to: URL(fileURLWithPath: arg("state")!), options: .atomic)
    }
}
app.setActivationPolicy(.regular)
let delegate = Target()
app.delegate = delegate
app.run()
