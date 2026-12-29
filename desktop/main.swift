// Asher AI — the desktop app.
//
//   Open it   → one window; the four local services start; the chat appears when they answer.
//   Close it  → the services stop, the model's memory is freed, then the app exits.
//               ⌘W, the red button, ⌘Q, Dock → Quit and logging out all take that one path.
//   Kill it   → bin/guard.sh, run by launchd, notices this process is gone and stops them.
//
// This is a window, not a second implementation. The chat is the web app on
// localhost:3200, and every start and stop is a script in ~/ai-lab/bin, so
// Terminal and the app cannot disagree. The window uses macOS's own web view:
// a bundled browser would cost memory the model needs.

import AppKit
import WebKit

let chatURL = URL(string: "http://localhost:3200")!
let lab = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ai-lab")
let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ai")

// MARK: - Scripts

/// Runs one of ~/ai-lab/bin's scripts off the main thread. `done` is called on the main thread.
@discardableResult
func runScript(_ name: String, env extra: [String: String] = [:], done: @escaping (Int32, String) -> Void) -> Process? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = [lab.appendingPathComponent("bin/\(name)").path]
    p.environment = ProcessInfo.processInfo.environment.merging(extra) { $1 }
    p.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch {
        DispatchQueue.main.async { done(127, "Could not run \(name): \(error.localizedDescription)") }
        return nil
    }
    DispatchQueue.global(qos: .userInitiated).async {
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: out, as: UTF8.self)
        DispatchQueue.main.async { done(p.terminationStatus, text) }
    }
    return p
}

// MARK: - Window pieces

/// The web view covers the title bar, so this strip is what you drag the window by.
final class DragStrip: NSView {
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
    }
}

/// The five theme colours the start-up screen needs, remembered from the last
/// time the chat was open so both screens match. Numbers only: nothing the
/// page sends is ever inserted as text.
struct Palette {
    static let keys = ["bg", "text", "dim", "accent", "error"]
    var rgb: [String: [Int]] = [
        "bg": [10, 14, 26], "text": [238, 241, 248], "dim": [146, 155, 176],
        "accent": [60, 211, 224], "error": [240, 105, 105],
    ]

    init(_ raw: Any?) {
        guard let raw = raw as? [String: Any] else { return }
        for k in Palette.keys {
            if let v = raw[k] as? [Int], v.count == 3, v.allSatisfy({ (0...255).contains($0) }) { rgb[k] = v }
        }
    }
    var css: String {
        Palette.keys.map { k in "--\(k):rgb(\(rgb[k]!.map(String.init).joined(separator: " ")))" }.joined(separator: ";")
    }
    var background: NSColor {
        let c = rgb["bg"]!.map { CGFloat($0) / 255 }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
    }
    var isDark: Bool { rgb["bg"]!.reduce(0, +) < 384 }
}

// MARK: - Dock icon

/// The eye in the Dock icon shows what Asher AI is doing: it pulses while
/// starting or replying, goes dark while stopping or after a failure, and is
/// otherwise the ordinary, still icon. macOS always shows the still one while
/// the app is closed. Two small images at ten frames a second, and nothing at
/// all when idle, so it costs the model nothing noticeable.
final class DockIcon: NSView {
    enum Eye { case still, pulsing, dark }

    private let base = NSImage(named: "dock-base"), glow = NSImage(named: "dock-glow")
    private var timer: Timer?
    private var started = Date()
    private var strength: CGFloat = 1

    var eye = Eye.still {
        didSet {
            guard eye != oldValue else { return }
            timer?.invalidate()
            timer = nil
            let tile = NSApp.dockTile
            let moving = eye == .pulsing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            tile.contentView = eye == .dark || moving ? self : nil
            if moving {
                started = Date()
                let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
                RunLoop.main.add(t, forMode: .common)
                timer = t
                tick()
            } else {
                strength = 0
                tile.display()
            }
        }
    }

    private func tick() {
        let wave = cos(Date().timeIntervalSince(started) * 2 * .pi / 1.6)
        strength = 0.6 + 0.4 * CGFloat(wave)
        NSApp.dockTile.display()
    }

    override func draw(_ dirtyRect: NSRect) {
        base?.draw(in: bounds)
        glow?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: strength)
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Phase { case starting, online, failed, stopping }

    private var window: NSWindow!
    private var web: WKWebView!
    private var phase = Phase.starting {
        didSet { dock.eye = phase == .starting ? .pulsing : phase == .online ? .still : .dark }
    }
    private let dock = DockIcon(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
    private var starter: Process?
    private var attempt = 0            // a stale callback from an earlier start must not act on a later one
    private var startedAt = Date()
    private var readyToExit = false
    private var systemIsWaiting = false
    private var reopenRequested = false
    private var screen: [String: Any] = [:]
    private var screenShown = false
    private var signalSource: DispatchSourceSignal?
    private var palette = Palette(UserDefaults.standard.dictionary(forKey: "palette"))

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        buildWindow()
        // `kill` and the installer send SIGTERM. Treat it as Quit.
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { [weak self] in self?.quit() }
        s.resume()
        signalSource = s
        start()
    }

    // MARK: start

    private func start() {
        phase = .starting
        attempt += 1
        let mine = attempt
        startedAt = Date()
        showScreen(["mode": "starting", "rows": rows("")])

        // The pid arms bin/guard.sh, which cleans up if this app is killed.
        // Only this script's own check opens the chat: straight after a force quit
        // the old services can still answer for a moment while they are stopped.
        starter = runScript("start-all.sh", env: ["ASHER_APP_PID": "\(getpid())"]) { [weak self] code, output in
            guard let self, self.attempt == mine, self.phase == .starting else { return }
            self.starter = nil
            if code != 0 { return self.fail(output) }
            // The script saw everything answer, or gave up waiting. Look once more.
            runScript("stack-oneline.sh") { _, line in
                guard self.attempt == mine, self.phase == .starting else { return }
                self.isReady(line) ? self.openChat() : self.fail(output)
            }
        }
        poll(mine)
    }

    private func poll(_ mine: Int) {
        runScript("stack-oneline.sh") { [weak self] _, line in
            guard let self, self.attempt == mine, self.phase == .starting else { return }
            self.updateScreen(["mode": "starting", "rows": self.rows(line),
                               "seconds": Int(Date().timeIntervalSince(self.startedAt))])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.poll(mine) }
        }
    }

    private func up(_ name: String, _ line: String) -> Bool { line.contains("\(name) ●") }
    /// Notes search is optional: the chat works without it and says so itself.
    private func isReady(_ line: String) -> Bool { up("model", line) && up("gateway", line) && up("ui", line) }
    private func rows(_ line: String) -> [[String: Any]] {
        [("model", "Model"), ("gateway", "Gateway"), ("knowledge", "Notes search"), ("ui", "Chat")]
            .map { ["label": $0.1, "up": up($0.0, line)] }
    }

    private func openChat() {
        phase = .online
        screenShown = false
        web.load(URLRequest(url: chatURL))
    }

    private func fail(_ output: String) {
        phase = .failed
        showScreen(["mode": "failed", "detail": String(output.suffix(1500))])
    }

    // MARK: stop

    @objc func restartServices() {
        guard phase == .online || phase == .failed else { return }
        phase = .starting
        attempt += 1
        let mine = attempt
        showScreen(["mode": "restarting"])
        runScript("stop-all.sh") { [weak self] _, _ in
            guard let self, self.attempt == mine, self.phase == .starting else { return }
            self.start()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        quit()
        return false   // stay visible, saying what is happening, until the services are gone
    }

    /// The one way out. The app keeps running normally while the services stop
    /// and only then terminates, so it can still draw, and still be reopened.
    @objc func quit() {
        guard phase != .stopping else { return }
        let wasOnline = phase == .online
        send("stop")   // a reply in progress is saved as far as it got
        phase = .stopping
        reopenRequested = false
        attempt += 1
        starter?.terminate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasOnline ? 0.4 : 0)) {
            self.showScreen(["mode": "stopping"])
            self.stopServices()
        }
    }

    private func stopServices() {
        runScript("stop-all.sh") { code, output in
            if code == 0 { return self.servicesStopped() }
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = "Some Asher AI services did not stop"
            a.informativeText = String(output.suffix(600))
            a.addButton(withTitle: "Try Again")
            a.addButton(withTitle: "Quit Anyway")
            if a.runModal() == .alertFirstButtonReturn { self.stopServices() } else { self.servicesStopped() }
        }
    }

    private func servicesStopped() {
        if systemIsWaiting { return NSApp.reply(toApplicationShouldTerminate: true) }
        if reopenRequested { return start() }
        readyToExit = true
        NSApp.terminate(nil)
    }

    /// Dock → Quit, a quit request from another app, and logging out arrive here.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if readyToExit { return .terminateNow }
        // Log out, restart and shut down give a reason. macOS must be told to
        // wait for us; a plain "cancel" would call the whole log-out off.
        // .terminateLater is used only here: it parks the main queue if entered
        // from a main-queue block, and then nothing would ever stop.
        let reason = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))
        if reason != nil { systemIsWaiting = true }
        quit()
        return reason != nil ? .terminateLater : .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        if phase == .stopping {   // opened again before it had finished closing
            reopenRequested = true
            showScreen(["mode": "restarting"])
        }
        return true
    }

    // MARK: the start-up and shutdown screen

    private func showScreen(_ state: [String: Any]) {
        screen = state
        screenShown = false
        guard let url = Bundle.main.url(forResource: "screen", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8) else { return }
        web.stopLoading()
        web.loadHTMLString(html.replacingOccurrences(of: "/*PALETTE*/", with: palette.css), baseURL: nil)
    }

    private func updateScreen(_ state: [String: Any]) {
        screen = state
        guard screenShown, let data = try? JSONSerialization.data(withJSONObject: state) else { return }
        web.evaluateJavaScript("render(\(String(decoding: data, as: UTF8.self)))")
    }

    // MARK: web view

    /// Marks the page as running in the app (so it leaves room for the window
    /// buttons) and reports the theme's colours whenever they change.
    private static let pageScript = """
    document.documentElement.dataset.shell = "desktop";
    addEventListener("DOMContentLoaded", () => {
      const root = document.documentElement, c = document.createElement("canvas");
      c.width = c.height = 1;
      const g = c.getContext("2d", { willReadFrequently: true });
      const report = () => {
        const s = getComputedStyle(root), out = {};
        for (const k of ["bg", "text", "dim", "accent", "error"]) {
          g.fillStyle = s.getPropertyValue("--" + k).trim();
          g.fillRect(0, 0, 1, 1);
          out[k] = Array.from(g.getImageData(0, 0, 1, 1).data).slice(0, 3);
        }
        webkit.messageHandlers.asher.postMessage({ palette: out });
      };
      if (location.host !== "localhost:3200") return;
      report();
      new MutationObserver(report).observe(root, { attributes: true, attributeFilter: ["data-theme"] });
    });
    """

    private func buildWindow() {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "asher")
        config.userContentController.addUserScript(
            WKUserScript(source: App.pageScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.setValue(false, forKey: "drawsBackground")   // the window's colour shows instead of a white flash
        let zoom = UserDefaults.standard.double(forKey: "zoom")
        if zoom > 0 { web.pageZoom = zoom }

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Asher AI"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 520)
        window.tabbingMode = .disallowed
        window.delegate = self
        applyPalette()

        let content = NSView()
        let strip = DragStrip()
        for v in [web!, strip] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: content.topAnchor),
            web.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            strip.topAnchor.constraint(equalTo: content.topAnchor),
            strip.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: 28),
        ])
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("main")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func applyPalette() {
        window.backgroundColor = palette.background
        window.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
    }

    /// What pages may ask of the app. Only our own two pages are ever loaded,
    /// and the list is short on purpose: nothing here takes a path or a command.
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
        if let p = body["palette"] {
            palette = Palette(p)
            UserDefaults.standard.set(palette.rgb, forKey: "palette")
            applyPalette()
        }
        if let text = body["copy"] as? String {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        if let busy = body["busy"] as? Bool, phase == .online { dock.eye = busy ? .pulsing : .still }
        switch body["command"] as? String {
        case "restart": restartServices()
        case "logs": showLogs()
        case "quit": quit()
        default: break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // "about:blank" is the built-in screen: hand it its latest state.
        guard webView.url?.host == nil, phase != .online else { return }
        screenShown = true
        updateScreen(screen)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        guard phase == .online, e.code != NSURLErrorCancelled else { return }
        fail("The chat page did not load: \(e.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // macOS may reclaim the page under memory pressure. The chats are on disk.
        if phase == .online { web.load(URLRequest(url: chatURL)) } else { showScreen(screen) }
    }

    /// The window only ever shows Asher AI. Any other link opens in the default browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        let ours = url.scheme == "about" || (url.scheme == "http" && url.host == "localhost" && url.port == 3200)
        if ours && action.targetFrame != nil { return decisionHandler(.allow) }
        if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme ?? "") {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    // The web app uses confirm(), prompt() and file inputs. A web view ignores
    // all of them unless the app supplies the dialogs.

    private func dialog(_ message: String, cancel: Bool) -> NSAlert {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: "OK")
        if cancel { a.addButton(withTitle: "Cancel") }
        return a
    }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        dialog(message, cancel: false).beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        dialog(message, cancel: true).beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = dialog(prompt, cancel: true)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        a.window.initialFirstResponder = field
        a.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func webView(_ w: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    // MARK: menu

    private func send(_ command: String) {
        guard phase == .online else { return }
        web.evaluateJavaScript("dispatchEvent(new CustomEvent('asher:command', { detail: '\(command)' }))")
    }
    @objc func newChat() { send("new-chat") }
    @objc func settings() { send("settings") }
    @objc func reloadPage() { if phase == .online { web.reload() } }
    @objc func showLogs() { NSWorkspace.shared.open(logs) }
    @objc func zoomIn() { zoom(to: web.pageZoom + 0.1) }
    @objc func zoomOut() { zoom(to: web.pageZoom - 0.1) }
    @objc func zoomReset() { zoom(to: 1) }
    private func zoom(to z: CGFloat) {
        web.pageZoom = min(2, max(0.6, z))
        UserDefaults.standard.set(Double(web.pageZoom), forKey: "zoom")
    }

    private func buildMenu() {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let holder = NSMenuItem(), m = NSMenu(title: title)
            items.forEach(m.addItem)
            holder.submenu = m
            bar.addItem(holder)
            return m
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", mine: Bool = false,
                  _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            if mine { i.target = self }   // otherwise it goes to whatever has focus, e.g. Copy
            return i
        }
        let line = NSMenuItem.separator
        _ = menu("Asher AI", [
            item("About Asher AI", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), line(),
            item("Settings…", #selector(settings), ",", mine: true), line(),
            item("Restart Services", #selector(restartServices), mine: true),
            item("Show Logs in Finder", #selector(showLogs), mine: true), line(),
            item("Hide Asher AI", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), line(),
            item("Quit Asher AI and Stop Services", #selector(quit), "q", mine: true),
        ])
        _ = menu("File", [
            item("New Chat", #selector(newChat), "n", mine: true), line(),
            item("Close and Stop Services", #selector(NSWindow.performClose(_:)), "w"),
        ])
        _ = menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]), line(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        _ = menu("View", [
            item("Reload", #selector(reloadPage), "r", mine: true), line(),
            item("Actual Size", #selector(zoomReset), "0", mine: true),
            item("Zoom In", #selector(zoomIn), "=", mine: true),
            item("Zoom Out", #selector(zoomOut), "-", mine: true), line(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        NSApp.windowsMenu = menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
        ])
        NSApp.mainMenu = bar
    }
}

// MARK: - Entry point

// One copy only. A second one would stop the services under the first when it closed.
if let id = Bundle.main.bundleIdentifier,
   let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != getpid() }) {
    other.activate(options: [.activateAllWindows])
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
