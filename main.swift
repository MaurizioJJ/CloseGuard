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
    @Published var working = false // clicks are really being guarded: drives the icon and the setup help

    func add(_ id: String?) {
        guard let id, !bundleIDs.contains(id) else { return }
        bundleIDs.append(id)
    }
}

// MARK: - Click interception

let systemWide = AXUIElementCreateSystemWide()
_ = AXUIElementSetMessagingTimeout(systemWide, 0.3) // a hung app must not freeze every click

struct CloseClick {
    let button: AXUIElement
    let app: NSRunningApplication
    let point: CGPoint // global, top-left origin
    let all: Bool // Option-click closes all windows of the app
    var name: String { app.localizedName ?? app.bundleIdentifier ?? "app" }
    var question: String { all ? "Close all \(name) windows?" : "Close this \(name) window?" }
}

var held: CloseClick? // mouse is down on a guarded close button; the matching mouse-up is ours
var asking: CloseClick? // the window in question: a click on another close button changes it, never queues a second question
var openAlert: NSAlert?
var tap: CFMachPort?
var tapSource: CFRunLoopSource?
var clicksAtLastSeen: UInt32 = 0
var refused = false // macOS lets us hold clicks, but not see what is under them: nothing is guarded
func systemClicks() -> UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown) }

// Returns the click if it hits a protected app's close button.
@MainActor func guardedCloseClick(_ event: CGEvent) -> CloseClick? {
    // Ask the Accessibility API only inside windows of protected apps: other apps' clicks must not wait for it.
    let p = event.location
    // A click on the question itself: asking about our own window would make this thread wait for itself.
    if let window = openAlert?.window, window.frame.contains(appKitPoint(p)) { return nil }
    let pids = Set(NSWorkspace.shared.runningApplications
        .filter { Store.shared.guarded.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier))
    guard !pids.isEmpty else { return nil }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
    guard windows.contains(where: {
        guard let pid = $0[kCGWindowOwnerPID] as? pid_t, pids.contains(pid), let b = $0[kCGWindowBounds] else { return false }
        return CGRect(dictionaryRepresentation: b as! CFDictionary)?.contains(p) ?? false
    }) else { return nil }

    var hit: AXUIElement?
    let answer = AXUIElementCopyElementAtPosition(systemWide, Float(p.x), Float(p.y), &hit)
    if (answer == .apiDisabled) != refused { refused = answer == .apiDisabled; log("accessibility answer: \(answer.rawValue)") }
    guard answer == .success, let el = hit else { return nil }
    var sub: CFTypeRef?
    AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub)
    guard (sub as? String) == kAXCloseButtonSubrole else { return nil }
    var pid: pid_t = 0
    AXUIElementGetPid(el, &pid)
    guard pids.contains(pid), let app = NSRunningApplication(processIdentifier: pid) else { return nil }
    return CloseClick(button: el, app: app, point: p, all: event.flags.contains(.maskAlternate))
}

// Shows the alert on the desktop of the click and returns true for the first button.
// CloseGuard is never activated: macOS may refuse that (the keyboard would then stay with the app behind
// the question). A non-activating panel takes the keyboard and leaves the user's app in front.
@MainActor func ask(_ alert: NSAlert, at p: CGPoint) -> Bool {
    // If CloseGuard does become active, macOS must not jump to the desktop of the settings window.
    NSApp.windows.filter { $0.styleMask.contains(.titled) && !$0.isOnActiveSpace }.forEach { $0.orderOut(nil) }
    alert.window.styleMask.insert(.nonactivatingPanel)
    alert.window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    openAlert = alert
    defer { openAlert = nil }
    // runModal centers the alert on the main display first: move it once it is open.
    RunLoop.main.perform(inModes: [.modalPanel]) { MainActor.assumeIsolated { place(alert.window, at: p) } }
    return alert.runModal() == .alertFirstButtonReturn
}

// Event taps use top-left coordinates from the primary display; AppKit uses bottom-left.
@MainActor func appKitPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y) }

// Brings the window to the front on the display of the click.
@MainActor func place(_ window: NSWindow, at p: CGPoint) {
    if let f = NSScreen.screens.first(where: { NSMouseInRect(appKitPoint(p), $0.frame, false) })?.visibleFrame {
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.midY + f.height / 6 - size.height / 2))
    }
    window.orderFrontRegardless()
    window.makeKey()
}

@MainActor func confirm() {
    guard let first = asking else { return }
    let alert = NSAlert()
    alert.messageText = first.question
    alert.addButton(withTitle: "Close")
    alert.addButton(withTitle: "Cancel")
    let close = ask(alert, at: first.point)
    let click = asking ?? first // a later click on another close button may have replaced it
    asking = nil
    // Not on the main thread: a hung app would hold up every click.
    if close { DispatchQueue.global(qos: .userInitiated).async { press(click) } }
}

func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}

func press(_ click: CloseClick) {
    var buttons = [click.button]
    if click.all, let windows = attribute(AXUIElementCreateApplication(click.app.processIdentifier), kAXWindowsAttribute) as? [AXUIElement] {
        let all = windows.compactMap { attribute($0, kAXCloseButtonAttribute) }.map { $0 as! AXUIElement }
        if !all.isEmpty { buttons = all }
    }
    // A slow app answers .cannotComplete although it closes (for example while it asks to save): not a failure.
    let results = buttons.map { AXUIElementPerformAction($0, kAXPressAction as CFString) }
    guard !results.contains(where: { $0 == .success || $0 == .cannotComplete }), !click.app.isTerminated else { return }
    log("close failed: \(results.map(\.rawValue))")
    NSSound.beep()
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    MainActor.assumeIsolated { // the tap runs on the main run loop
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            log("tap disabled (\(type.rawValue))")
            // Never re-enable it here: without permission that blocks every click on the Mac, again and again.
            // The next check makes a new tap, if the permission is still there.
            (NSApp.delegate as? AppDelegate)?.tapFailed()
        case .leftMouseDown:
            clicksAtLastSeen = systemClicks()
            held = guardedCloseClick(event)
            if held != nil { return nil }
        case .leftMouseUp:
            guard let click = held else { break }
            held = nil
            // Like a normal button: moving off it before letting go cancels.
            // ponytail: fixed 10 pt radius around the press, read the button's frame if a bigger button needs it
            guard hypot(event.location.x - click.point.x, event.location.y - click.point.y) <= 10 else { return nil }
            let first = asking == nil
            asking = click
            if first {
                // Not DispatchQueue.main: a modal question inside a main-queue block stops that queue until it closes.
                RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { confirm() } }
            } else if let openAlert {
                openAlert.messageText = click.question
                place(openAlert.window, at: click.point)
            }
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
            Text("CloseGuard needs your permission in System Settings to see the click. It sends nothing over the network.")
                .foregroundStyle(.secondary)
            Link("Read the guide on GitHub", destination: repo)
        }
        .font(.callout)
        .frame(width: 300)
        .padding(16)
    }
}

struct SetupView: View {
    // macOS 27.3 moved apps like this one out of Accessibility, for new permissions only.
    static let newPane = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("CloseGuard is not protecting your windows", systemImage: "exclamationmark.triangle.fill").font(.headline)
            Text(Self.newPane
                 ? "It needs your permission. In System Settings › Privacy & Security › System & App Protection Override, click +, add CloseGuard, and allow it for the apps in the list below."
                 : "It needs your permission. In System Settings › Privacy & Security › Accessibility, turn on CloseGuard. If it is already on, remove it with − and add it again.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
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
            if !store.working { SetupView() }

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
    let warning = NSMenuItem(title: "Not protecting: show how to fix it…", action: #selector(showSettings), keyEquivalent: "")
    lazy var window: NSWindow = {
        let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        w.title = "CloseGuard"
        w.isReleasedWhenClosed = false
        return w
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        let m = NSMenu()
        warning.target = self
        m.addItem(warning)
        m.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Quit CloseGuard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
        showStatus()
        // The first icon comes from a system service that can take very long to answer (99 seconds seen).
        // Wait for it in the background, before any click is held: a question that waits would block the mouse.
        let loading = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            _ = NSWorkspace.shared.icon(forFile: "/Applications")
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    log(String(format: "icons ready after %.1f s", Date().timeIntervalSince(loading)))
                    self.iconsReady = true
                    self.checkGuard(prompt: true)
                }
            }
        }
        // Keep checking: at login the permission can arrive late, and it can be taken away at any time.
        let timer = Timer(timeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { self.checkGuard(prompt: false) } }
        RunLoop.main.add(timer, forMode: .common)
        // macOS announces permission changes: check at once instead of up to 2 seconds later.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { log("permission change announced"); self.checkGuard(prompt: false) }
        }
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

    // macOS keeps answering "trusted" for a while after the permission is taken away. A new tap is refused at once.
    func canTap() -> Bool {
        guard let probe = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                            eventsOfInterest: 1 << CGEventType.null.rawValue,
                                            callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil) else { return false }
        CFMachPortInvalidate(probe)
        return true
    }

    // Creates the tap once permission is there, and notices when the guard stops working.
    var iconsReady = false
    func checkGuard(prompt: Bool) {
        guard iconsReady else { return }
        let ax = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): prompt] as CFDictionary)
        // Probe only while a tap exists: a refused try before the permission comes may delay it.
        let trusted = ax && (tap == nil || canTap())
        if tap != nil && !trusted { restart(); return }
        // Permission is not enough: the tap must also see the clicks the system counts.
        let deaf = tap != nil && systemClicks() &- clicksAtLastSeen >= 3
        if deaf { removeTap() }
        // A tap that keeps failing would block clicks at every try: then try only twice a minute.
        if trusted && tap == nil && (deafTaps < 2 || Date().timeIntervalSince(lastTry) > 30) { addTap() }
        // One deaf spell can have an innocent cause (a stall, a locked screen): warn if a new tap is deaf too.
        if deaf { deafTaps += 1 } else if tap != nil && clicksAtLastSeen != clicksAtCreation { deafTaps = 0 }
        let working = trusted && tap != nil && !refused && deafTaps < 2
        let signs = "working=\(working) ax=\(ax) trusted=\(trusted) tap=\(tap == nil ? "nil" : "ok") refused=\(refused) deaf=\(deafTaps)"
        if signs != lastSigns { log(signs); lastSigns = signs }
        if working != Store.shared.working {
            Store.shared.working = working
            showStatus()
        }
    }

    // The permission was taken away. macOS keeps the refusal for this process even when it is given again,
    // so let go of the mouse and start over: a new process notices a new permission, and its window says what to do.
    func restart() {
        removeTap() // first of all: a tap without permission blocks every click on the Mac
        log("working=false: permission lost, restarting")
        Store.shared.working = false
        showStatus()
        guard ProcessInfo.processInfo.systemUptime - started > 10 else { return } // never in a loop
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            if let error { log("restart failed: \(error)") } else { exit(0) }
        }
    }
    let started = ProcessInfo.processInfo.systemUptime

    func tapFailed() {
        removeTap()
        deafTaps += 1
    }

    var lastSigns = ""
    var lastTry = Date.distantPast
    var deafTaps = 0
    var clicksAtCreation: UInt32 = 0

    func showStatus() {
        let ok = Store.shared.working
        item.button?.image = NSImage(systemSymbolName: ok ? "xmark.octagon.fill" : "exclamationmark.triangle.fill",
                                     accessibilityDescription: ok ? "CloseGuard" : "CloseGuard is not protecting your windows")
        warning.isHidden = ok
    }

    func addTap() {
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        lastTry = Date()
        clicksAtCreation = systemClicks()
        clicksAtLastSeen = clicksAtCreation
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: nil)
        guard let tap else { return }
        tapSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func removeTap() {
        guard let old = tap else { return }
        CGEvent.tapEnable(tap: old, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CFMachPortInvalidate(old)
        tap = nil
        held = nil
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
