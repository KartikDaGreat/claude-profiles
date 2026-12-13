// Claude Profiles — menu bar switcher that runs one Claude Desktop per account,
// side by side, each with its own data folder (Electron's --user-data-dir).
// No login data is read or copied: each profile signs in once, in its own window.

import AppKit
import Carbon.HIToolbox
import ServiceManagement

let claudeBundleID = "com.anthropic.claudefordesktop"
let defaultDataDir = normalize("~/Library/Application Support/Claude")

// MARK: - Profiles

struct Profile: Codable {
    var name: String
    /// nil = Claude's normal data folder (the copy you get from the Dock).
    var dataDir: String?
    /// Optional Chrome profile folder (e.g. "Profile 2", see chrome://version → Profile Path)
    /// opened alongside this Claude copy, so Claude in Chrome has its own signed-in browser.
    var chromeProfile: String?

    /// Key used to match a running instance: nil means the default folder.
    var key: String? {
        guard let d = dataDir else { return nil }
        let n = normalize(d)
        return n == defaultDataDir ? nil : n
    }
}

func normalize(_ path: String) -> String {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
}

enum ProfileStore {
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ClaudeProfiles")
    static let file = dir.appendingPathComponent("profiles.json")

    static func load() -> [Profile] {
        if let data = try? Data(contentsOf: file),
           let profiles = try? JSONDecoder().decode([Profile].self, from: data), !profiles.isEmpty {
            return profiles
        }
        let defaults = [
            Profile(name: "Work", dataDir: nil, chromeProfile: nil),
            Profile(name: "Personal", dataDir: "~/Library/Application Support/Claude-Personal", chromeProfile: nil),
        ]
        save(defaults)
        return defaults
    }

    static func save(_ profiles: [Profile]) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? enc.encode(profiles).write(to: file)
    }
}

// MARK: - Finding running Claude instances

/// Command-line arguments of another process (KERN_PROCARGS2).
func processArguments(pid: pid_t) -> [String] {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
    let argc = buf.withUnsafeBytes { $0.load(as: Int32.self) }
    var i = MemoryLayout<Int32>.size
    while i < size && buf[i] != 0 { i += 1 }   // skip exec path
    while i < size && buf[i] == 0 { i += 1 }   // skip padding
    var args: [String] = []
    while args.count < Int(argc) && i < size {
        let start = i
        while i < size && buf[i] != 0 { i += 1 }
        args.append(String(decoding: buf[start..<i], as: UTF8.self))
        i += 1
    }
    return args
}

struct Instance {
    let app: NSRunningApplication
    let key: String?   // nil = default data folder
}

func runningInstances() -> [Instance] {
    NSWorkspace.shared.runningApplications
        .filter { $0.bundleIdentifier == claudeBundleID && !$0.isTerminated }
        .map { app in
            let flag = "--user-data-dir="
            let dir = processArguments(pid: app.processIdentifier)
                .first { $0.hasPrefix(flag) }
                .map { normalize(String($0.dropFirst(flag.count))) }
            return Instance(app: app, key: (dir == defaultDataDir) ? nil : dir)
        }
}

func instance(for p: Profile) -> NSRunningApplication? {
    runningInstances().first { $0.key == p.key }?.app
}

func hasOnScreenWindow(pid: pid_t) -> Bool {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return true }
    return list.contains {
        ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
    }
}

/// Send an Apple event straight to one process (not "the" Claude app, which is ambiguous).
func sendEvent(to pid: pid_t, eventClass: UInt32, eventID: UInt32, url: String? = nil) {
    let target = NSAppleEventDescriptor(processIdentifier: pid)
    let ev = NSAppleEventDescriptor(eventClass: AEEventClass(eventClass), eventID: AEEventID(eventID),
                                    targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                                    transactionID: AETransactionID(kAnyTransactionID))
    if let url { ev.setParam(NSAppleEventDescriptor(string: url), forKeyword: AEKeyword(keyDirectObject)) }
    _ = try? ev.sendEvent(options: [.noReply], timeout: 3)
}

// MARK: - Actions

enum Claude {
    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) }

    /// Bring the profile's window forward, launching it if needed.
    static func open(_ p: Profile, completion: ((Error?) -> Void)? = nil) {
        if let app = instance(for: p) {
            app.unhide()
            app.activate()
            if !hasOnScreenWindow(pid: app.processIdentifier) {
                // Window was closed but the app is still running: ask it to reopen one.
                sendEvent(to: app.processIdentifier, eventClass: kCoreEventClass, eventID: kAEReopenApplication)
            }
            completion?(nil)
            return
        }
        launch(p, completion: completion)
    }

    static func launch(_ p: Profile, completion: ((Error?) -> Void)? = nil) {
        guard let url = appURL else {
            completion?(NSError(domain: "ClaudeProfiles", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Claude Desktop is not installed."]))
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true   // a second copy, not the one already running
        cfg.activates = true
        if let dir = p.key {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            cfg.arguments = ["--user-data-dir=\(dir)"]
        }
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
            DispatchQueue.main.async {
                // A freshly started Claude copy also gets its Chrome window.
                if err == nil { Chrome.open(p) }
                completion?(err)
            }
        }
    }

    static func quit(_ p: Profile) { instance(for: p)?.terminate() }

    /// Quit every instance except `p`; calls back with true once they are gone.
    static func quitOthers(than p: Profile, completion: @escaping (Bool) -> Void) {
        let others = runningInstances().filter { $0.key != p.key }.map(\.app)
        others.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(20)
        func poll() {
            if others.allSatisfy(\.isTerminated) { completion(true); return }
            if Date() > deadline { completion(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: poll)
        }
        poll()
    }
}

enum Chrome {
    /// Open a window in the profile's Chrome profile (Chrome hands it to the running copy if there is one).
    static func open(_ p: Profile) {
        guard let dir = p.chromeProfile, !dir.isEmpty,
              NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-na", "Google Chrome", "--args", "--profile-directory=\(dir)"]
        try? task.run()
    }
}

// MARK: - Global hotkeys (⌃⌥⌘1…9), Carbon API: no Accessibility permission needed

var hotKeyAction: ((Int) -> Void)?
var hotKeyRefs: [EventHotKeyRef?] = []

func registerHotKeys(count: Int) {
    hotKeyRefs.forEach { if let r = $0 { UnregisterEventHotKey(r) } }
    hotKeyRefs.removeAll()
    let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                 kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    for i in 0..<min(count, codes.count) {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x43505246), id: UInt32(i))   // 'CPRF'
        RegisterEventHotKey(UInt32(codes[i]), UInt32(controlKey | optionKey | cmdKey), id,
                            GetApplicationEventTarget(), 0, &ref)
        hotKeyRefs.append(ref)
    }
}

func installHotKeyHandler() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        hotKeyAction?(Int(id.id))
        return noErr
    }, 1, &spec, nil, nil)
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    var profiles: [Profile] = []

    func applicationDidFinishLaunching(_ note: Notification) {
        profiles = ProfileStore.load()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "person.2.circle", accessibilityDescription: "Claude Profiles")
        img?.isTemplate = true
        statusItem.button?.image = img
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        installHotKeyHandler()
        hotKeyAction = { [weak self] i in
            guard let self, i < self.profiles.count else { return }
            self.openProfile(self.profiles[i])
        }
        registerHotKeys(count: profiles.count)

        // Started at login (or right after boot): bring every profile up, already signed in.
        // Started by hand (Spotlight, Finder): show the switcher menu.
        let ev = NSAppleEventManager.shared().currentAppleEvent
        let asLoginItem = ev?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let atStartup = asLoginItem || ProcessInfo.processInfo.systemUptime < 300
        if atStartup {
            if openAllAtStartup { launchMissingProfiles() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.showMenu() }
        }
    }

    /// Opening the app again (e.g. from Spotlight) while it runs: show the switcher menu.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMenu()
        return false
    }

    func showMenu() {
        NSApp.activate()
        statusItem.button?.performClick(nil)
    }

    var openAllAtStartup: Bool {
        get { UserDefaults.standard.object(forKey: "openAllAtStartup") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "openAllAtStartup") }
    }

    /// Launch profiles that aren't running yet, staggered, without refocusing ones that are.
    func launchMissingProfiles() {
        let missing = profiles.filter { instance(for: $0) == nil }
        for (i, p) in missing.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 2) {
                if instance(for: p) == nil { self.openProfile(p) }
            }
        }
    }

    @objc func toggleOpenAllAtStartup() { openAllAtStartup.toggle() }

    // Rebuild every time the menu opens so running state is fresh.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let running = Set(runningInstances().map { $0.key ?? "" })

        for (i, p) in profiles.enumerated() {
            let item = NSMenuItem(title: p.name, action: #selector(openFromMenu(_:)), keyEquivalent: i < 9 ? "\(i + 1)" : "")
            item.keyEquivalentModifierMask = [.control, .option, .command]
            item.target = self
            item.tag = i
            item.state = running.contains(p.key ?? "") ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(makeItem("Open All", #selector(openAll)))

        let manage = NSMenuItem(title: "Manage", action: nil, keyEquivalent: "")
        let manageMenu = NSMenu()
        for (i, p) in profiles.enumerated() {
            let sub = NSMenu()
            sub.addItem(makeItem("Sign In (quits other Claude windows)…", #selector(signInFromMenu(_:)), tag: i))
            sub.addItem(makeItem("Finish Sign-In from Copied Link", #selector(finishSignInFromMenu(_:)), tag: i))
            if let c = p.chromeProfile, !c.isEmpty {
                sub.addItem(makeItem("Open Chrome Profile (\(c))", #selector(openChromeFromMenu(_:)), tag: i))
            }
            sub.addItem(.separator())
            sub.addItem(makeItem("Quit \(p.name)", #selector(quitFromMenu(_:)), tag: i))
            sub.addItem(makeItem("Show Data Folder", #selector(revealFromMenu(_:)), tag: i))
            let pi = NSMenuItem(title: p.name, action: nil, keyEquivalent: "")
            pi.submenu = sub
            manageMenu.addItem(pi)
        }
        manageMenu.addItem(.separator())
        manageMenu.addItem(makeItem("Edit Profiles…", #selector(editProfiles)))
        manageMenu.addItem(makeItem("Reload Profiles", #selector(reloadProfiles)))
        manage.submenu = manageMenu
        menu.addItem(manage)

        let login = makeItem("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        let startup = makeItem("Open All Profiles at Startup", #selector(toggleOpenAllAtStartup))
        startup.state = openAllAtStartup ? .on : .off
        menu.addItem(startup)
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Claude Profiles", #selector(quitSelf)))
    }

    func makeItem(_ title: String, _ action: Selector, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.tag = tag
        return item
    }

    func openProfile(_ p: Profile) {
        Claude.open(p) { err in if let err { self.alert("Couldn't open \(p.name)", err.localizedDescription) } }
    }

    @objc func openFromMenu(_ s: NSMenuItem) { openProfile(profiles[s.tag]) }

    @objc func openAll() {
        // Stagger launches so each copy grabs its own single-instance lock cleanly.
        for (i, p) in profiles.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.5) { self.openProfile(p) }
        }
    }

    @objc func openChromeFromMenu(_ s: NSMenuItem) { Chrome.open(profiles[s.tag]) }

    @objc func quitFromMenu(_ s: NSMenuItem) { Claude.quit(profiles[s.tag]) }

    @objc func revealFromMenu(_ s: NSMenuItem) {
        let p = profiles[s.tag]
        let path = p.key ?? defaultDataDir
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Claude's sign-in callback (claude://) goes to whichever copy started first,
    /// so the safe way to sign a profile in is to have it be the only one running.
    @objc func signInFromMenu(_ s: NSMenuItem) {
        let p = profiles[s.tag]
        let others = runningInstances().filter { $0.key != p.key }
        if !others.isEmpty {
            let names = profiles.filter { q in others.contains { $0.key == q.key } }.map(\.name)
            let label = names.isEmpty ? "the other Claude window" : names.joined(separator: ", ")
            let a = NSAlert()
            a.messageText = "Quit \(label) to sign in to \(p.name)?"
            a.informativeText = "Claude sends the sign-in back to whichever copy opened first, so \(p.name) has to be the only one running while you sign in. Any Code sessions running in \(label) will stop (you can resume them after)."
            a.addButton(withTitle: "Quit and Continue")
            a.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        Claude.quitOthers(than: p) { ok in
            guard ok else {
                self.alert("Another Claude window didn't quit", "Quit it yourself (⌘Q), then try again.")
                return
            }
            self.openProfile(p)
            self.alert("Sign in inside the \(p.name) window",
                       "When you're signed in, open your other profiles again from this menu. They stay signed in.")
        }
    }

    /// Alternative that keeps other profiles open: copy the "Open Claude" link from the
    /// browser's "Finish sign-in" page, then deliver it to this profile's process only.
    @objc func finishSignInFromMenu(_ s: NSMenuItem) {
        let p = profiles[s.tag]
        guard let link = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              link.lowercased().hasPrefix("claude://") else {
            alert("No Claude sign-in link copied",
                  "On the browser page that says \"Finish sign-in in the Claude app\", right-click \"Open Claude\" → Copy Link, then pick this again.")
            return
        }
        guard let app = instance(for: p) else {
            alert("\(p.name) isn't running", "Open \(p.name) first, start sign-in there, then copy the link.")
            return
        }
        sendEvent(to: app.processIdentifier, eventClass: UInt32(kInternetEventClass), eventID: UInt32(kAEGetURL), url: link)
        app.activate()
    }

    @objc func editProfiles() {
        _ = ProfileStore.load()
        NSWorkspace.shared.open(ProfileStore.file)
    }

    @objc func reloadProfiles() {
        profiles = ProfileStore.load()
        registerHotKeys(count: profiles.count)
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { alert("Couldn't change Launch at Login", error.localizedDescription) }
    }

    @objc func quitSelf() { NSApp.terminate(nil) }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate()
        a.runModal()
    }
}

// MARK: - Entry point (CLI flags for scripting/Raycast; otherwise menu bar app)

let args = CommandLine.arguments
if args.contains("--list") {
    let running = runningInstances()
    for (i, p) in ProfileStore.load().enumerated() {
        let pid = running.first { $0.key == p.key }.map { "running pid \($0.app.processIdentifier)" } ?? "not running"
        print("\(i + 1). \(p.name) — \(p.key ?? defaultDataDir + " (default)") — \(pid)")
    }
    let unknown = running.filter { r in !ProfileStore.load().contains { $0.key == r.key } }
    for u in unknown { print("?  unlisted instance pid \(u.app.processIdentifier) — \(u.key ?? "default")") }
    exit(0)
}
if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
    let name = args[i + 1]
    guard let p = ProfileStore.load().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
        FileHandle.standardError.write("No profile named \(name)\n".data(using: .utf8)!)
        exit(1)
    }
    Claude.open(p) { err in
        if let err { FileHandle.standardError.write("\(err.localizedDescription)\n".data(using: .utf8)!); exit(1) }
        exit(0)
    }
    RunLoop.main.run()
}

if let i = args.firstIndex(of: "--launch-at-login") {
    let mode = i + 1 < args.count ? args[i + 1] : "status"
    do {
        if mode == "on" { try SMAppService.mainApp.register() }
        if mode == "off" { try SMAppService.mainApp.unregister() }
    } catch {
        FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
    let s = SMAppService.mainApp.status
    print("launch at login: \(s == .enabled ? "on" : s == .requiresApproval ? "needs approval in System Settings › Login Items" : "off")")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
