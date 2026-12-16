// CloseGuard: asks for confirmation when you click the red close button
// of a window that belongs to a protected app. Protected apps are chosen in the settings window.
import Cocoa
import SwiftUI
import ServiceManagement

func log(_ msg: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CloseGuard.log")
    let line = "\(Date()) \(msg)\n"
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}
log("start pid=\(getpid())")

// MARK: - Protected apps (bundle IDs in UserDefaults)

@MainActor final class Store: ObservableObject {
    static let shared = Store()
    @Published var bundleIDs: [String] = UserDefaults.standard.stringArray(forKey: "apps") ?? [] {
        didSet { UserDefaults.standard.set(bundleIDs, forKey: "apps"); guarded = Set(bundleIDs) }
    }
    private(set) lazy var guarded = Set(bundleIDs)

    func add(_ id: String?) {
        guard let id, !bundleIDs.contains(id) else { return }
        bundleIDs.append(id)
    }
}

// MARK: - Click interception

let systemWide = AXUIElementCreateSystemWide()
_ = AXUIElementSetMessagingTimeout(systemWide, 0.3) // a hung app must not freeze every click
var swallowNextUp = false
var asking = false // a question is open: more clicks on close buttons must not queue more questions
var tap: CFMachPort?

// Returns the close button and app name if the click hits a protected app's close button.
@MainActor func guardedCloseButton(at p: CGPoint) -> (AXUIElement, String)? {
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(systemWide, Float(p.x), Float(p.y), &hit) == .success,
          let el = hit else { return nil }
    var sub: CFTypeRef?
    AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub)
    guard (sub as? String) == kAXCloseButtonSubrole else { return nil }
    var pid: pid_t = 0
    AXUIElementGetPid(el, &pid)
    guard let app = NSRunningApplication(processIdentifier: pid),
          let id = app.bundleIdentifier, Store.shared.guarded.contains(id) else { return nil }
    return (el, app.localizedName ?? id)
}

@MainActor func confirm(_ button: AXUIElement, _ appName: String, at p: CGPoint) {
    defer { asking = false }
    // Only the question comes to the front: hide the settings window, then give focus back.
    let previous = NSWorkspace.shared.frontmostApplication
    NSApp.windows.filter { $0.contentViewController is NSHostingController<SettingsView> }.forEach { $0.orderOut(nil) }
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = "Close this \(appName) window?"
    alert.addButton(withTitle: "Close")
    alert.addButton(withTitle: "Cancel")
    // Show the question on the display of the click, not always on the main display.
    // Event taps use top-left coordinates from the primary display; AppKit uses bottom-left.
    let flipped = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
    if let screen = NSScreen.screens.first(where: { NSMouseInRect(flipped, $0.frame, false) }) {
        DispatchQueue.main.async { // runModal centers the alert on the main display first: move it after
            let size = alert.window.frame.size, f = screen.visibleFrame
            alert.window.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.midY + f.height / 6 - size.height / 2))
        }
    }
    let close = alert.runModal() == .alertFirstButtonReturn
    previous?.activate()
    if close { AXUIElementPerformAction(button, kAXPressAction as CFString) }
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    MainActor.assumeIsolated { // the tap runs on the main run loop
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            log("tap disabled (\(type.rawValue)), re-enabling")
            swallowNextUp = false // the matching mouse-up may be lost: never eat a later, unrelated one
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            swallowNextUp = false
            if let (button, name) = guardedCloseButton(at: event.location) {
                swallowNextUp = true
                let p = event.location
                if !asking { asking = true; DispatchQueue.main.async { confirm(button, name, at: p) } }
                return nil
            }
        case .leftMouseUp where swallowNextUp:
            swallowNextUp = false
            return nil
        default: break
        }
        return Unmanaged.passUnretained(event)
    }
}

// MARK: - Settings window

struct AppRow: View {
    let bundleID: String
    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        HStack(spacing: 10) {
            Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) }
                  ?? NSImage(systemSymbolName: "questionmark.app", accessibilityDescription: nil)!)
                .resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.map { $0.deletingPathExtension().lastPathComponent } ?? bundleID)
                    .font(.body.weight(.medium))
                Text(bundleID).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

let repo = URL(string: "https://github.com/MaurizioJJ/CloseGuard")!
let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

struct InfoView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CloseGuard").font(.headline)
            Text("When you click the red close button of a window that belongs to an app in this list, CloseGuard asks first. Click Close to close the window, or Cancel to keep it open.")
            Text("CloseGuard needs Accessibility access to see the click. It sends nothing over the network.")
                .foregroundStyle(.secondary)
            Link("Read the guide on GitHub", destination: repo)
        }
        .font(.callout)
        .frame(width: 300)
        .padding(16)
    }
}

struct SettingsView: View {
    @ObservedObject var store = Store.shared
    @State private var selection = Set<String>()
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var showInfo = false

    var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                      && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                      && !store.bundleIDs.contains($0.bundleIdentifier!) }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Ask before closing windows of these apps", systemImage: "hand.raised.fill")
                .font(.headline)

            List(selection: $selection) {
                ForEach(store.bundleIDs, id: \.self) { AppRow(bundleID: $0) }
                    .onDelete { store.bundleIDs.remove(atOffsets: $0) }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .overlay {
                if store.bundleIDs.isEmpty {
                    ContentUnavailableView("No protected apps", systemImage: "app.dashed",
                                           description: Text("Click + to add an app."))
                }
            }
            .onDeleteCommand(perform: removeSelected)

            HStack {
                Menu {
                    Section("Running apps") {
                        ForEach(runningApps, id: \.processIdentifier) { app in
                            Button { store.add(app.bundleIdentifier) } label: {
                                Label { Text(app.localizedName ?? "") } icon: {
                                    Image(nsImage: app.icon ?? NSImage())
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Choose from Applications folder…", action: chooseApps)
                } label: { Image(systemName: "plus") }
                    .menuIndicator(.hidden)
                    .fixedSize()
                Button(action: removeSelected) { Image(systemName: "minus") }
                    .disabled(selection.isEmpty)
                Spacer()
                Toggle("Open at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, on in
                        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
                        catch { log("login item: \(error)"); openAtLogin = SMAppService.mainApp.status == .enabled }
                    }
            }

            HStack {
                Button { showInfo.toggle() } label: { Label("Info", systemImage: "info.circle") }
                    .popover(isPresented: $showInfo, arrowEdge: .bottom) { InfoView() }
                Spacer()
                Button("Version \(version)") { NSWorkspace.shared.open(repo.appendingPathComponent("releases")) }
                    .help("Open the releases page on GitHub")
            }
            .buttonStyle(.link)
            .controlSize(.small)
        }
        .padding(20)
        .frame(minWidth: 420, minHeight: 360)
    }

    func removeSelected() {
        store.bundleIDs.removeAll { selection.contains($0) }
        selection.removeAll()
    }

    func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { store.add(Bundle(url: $0)?.bundleIdentifier) }
    }
}

// MARK: - App

func processStart(_ pid: pid_t) -> Date? {
    var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.size
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let t = info.kp_proc.p_starttime
    return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6)
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    lazy var window: NSWindow = {
        let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        w.title = "CloseGuard"
        w.isReleasedWhenClosed = false
        return w
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        item.button?.image = NSImage(systemSymbolName: "xmark.octagon.fill", accessibilityDescription: "CloseGuard")
        let m = NSMenu()
        m.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Quit CloseGuard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
        startTap()
        // A launch at login stays quiet; a manual launch shows the window.
        // Login items no longer carry a "launched at login" flag, so also treat a start
        // within 60 seconds of the Dock (which starts with the user session) as a login.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let sinceDock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
            .flatMap { processStart($0.processIdentifier) }.map { Date().timeIntervalSince($0) }
        let atLogin = event?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil || (sinceDock ?? .infinity) < 60
        let needsSetup = Store.shared.bundleIDs.isEmpty
        log("launch: event=\(event.map { String(describing: $0.eventID) } ?? "none") sinceDock=\(sinceDock.map { Int($0) }.map(String.init) ?? "?")s atLogin=\(atLogin)")
        if !atLogin || needsSetup { showSettings() }
    }

    // Opening CloseGuard again (Spotlight, Finder) shows the window, even if the menu bar hides the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        let sender = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value
        log("reopen from pid=\(sender.map(String.init) ?? "?") \(sender.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier } ?? "")")
        showSettings(); return false
    }

    @objc func showSettings() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.center()
    }

    func startTap(prompt: Bool = true) {
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): prompt] as CFDictionary)
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        tap = trusted ? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: nil) : nil
        if prompt || tap != nil { log("trusted=\(trusted) tap=\(tap == nil ? "nil" : "ok")") }
        guard let tap else {
            // At login the permission can arrive late, and after a re-sign it must be granted again: keep checking.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.startTap(prompt: false) }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
