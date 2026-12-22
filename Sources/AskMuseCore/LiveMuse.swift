import AppKit
import ApplicationServices

public final class LiveMuse: MuseApp {
    static let bundleID = "com.meta.endo"
    private let interrupted: () -> Bool
    private var reported = false
    public init(interrupted: @escaping () -> Bool = { false }) { self.interrupted = interrupted }

    public static var trusted: Bool { AXIsProcessTrusted() }
    public static var installed: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    public static var version: String? { installed.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } }
    private var process: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first }
    public var isRunning: Bool { process != nil }

    private var liveWindows: [AXElement] {
        guard let pid = process?.processIdentifier else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 30)
        return (AXElement(ref: app).attribute("AXWindows") as? [AXUIElement] ?? []).map(AXElement.init)
    }
    public func windows() -> [Element] { liveWindows }

    public func openWindow() throws {
        guard Self.installed != nil else { throw MuseError(.unavailable, "aplikacja Muse nie jest zainstalowana") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", "-b", Self.bundleID]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw MuseError(.unavailable, "nie udało się uruchomić Muse") }
    }

    /// Muse's machine wakes when the app connects. Opens the app, gives focus straight back, and returns how to close it.
    /// An app that was already open stays open.
    public func openBriefly() throws -> () -> Void {
        let wasRunning = isRunning, front = NSWorkspace.shared.frontmostApplication
        try openWindow()
        if let front, front.bundleIdentifier != Self.bundleID {
            let end = now() + 3 // the app comes forward by itself while starting
            while now() < end {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) // keeps isActive current
                guard process?.isActive == true else { continue }
                front.activate()
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(front.processIdentifier), "AXFrontmost" as CFString, kCFBooleanTrue)
            }
        }
        return { [self] in
            guard !wasRunning, let app = process else { return }
            app.terminate()
            let end = now() + 5
            while now() < end, !app.isTerminated { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        }
    }

    /// A hidden or minimised window ignores input. Shows it and returns how to put it back.
    public func reveal() -> () -> Void {
        guard let app = process else { return {} }
        let hidden = app.isHidden
        let minimised = liveWindows.filter { $0.attribute("AXMinimized") as? Bool == true }
        guard hidden || !minimised.isEmpty else { return {} }
        let front = NSWorkspace.shared.frontmostApplication
        func minimise(_ on: Bool) { for w in minimised { AXUIElementSetAttributeValue(w.ref, "AXMinimized" as CFString, on as CFBoolean) } }
        // AXHidden, unlike unhide(), takes effect without an app run loop.
        func hide(_ on: Bool) { AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), "AXHidden" as CFString, on as CFBoolean) }
        if hidden { hide(false) }
        minimise(false)
        Thread.sleep(forTimeInterval: 1.5) // the page needs a moment to wake up
        if let front, front.processIdentifier != app.processIdentifier { front.activate() }
        return { [self] in
            minimise(true)
            if hidden { hide(true) }
            if let front, front.processIdentifier != app.processIdentifier, process?.isActive == true {
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(front.processIdentifier), "AXFrontmost" as CFString, kCFBooleanTrue)
            }
        }
    }

    public func now() -> Double { ProcessInfo.processInfo.systemUptime }
    public func sleep(_ seconds: Double) throws {
        Thread.sleep(forTimeInterval: seconds)
        if interrupted(), !reported { reported = true; throw MuseError(.interrupted, "przerwano") }
    }

    private func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], to pid: pid_t) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = flags; e?.postToPid(pid)
            Thread.sleep(forTimeInterval: 0.04)
        }
    }
    /// Keys only reach a window that is main within Muse; after hiding or minimising none is.
    private func makeWindowMain() {
        guard let w = liveWindows.first, w.attribute("AXMain") as? Bool != true else { return }
        AXUIElementSetAttributeValue(w.ref, "AXMain" as CFString, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 0.3)
    }
    public func pressReturn(on element: Element) {
        makeWindowMain()
        // Return in a composer would send a draft, so the focus is checked last.
        if !element.focused { element.focus(); Thread.sleep(forTimeInterval: 0.1) }
        guard element.focused, let p = process else { return }
        key(36, to: p.processIdentifier)
    }
    public func pressEscape() {
        makeWindowMain()
        if let p = process { key(53, to: p.processIdentifier) }
    }

    // MARK: file dialog

    private var sheet: AXElement? { liveWindows.lazy.flatMap(\.children).first { $0.role == "AXSheet" } as? AXElement }
    /// Skips the contents of file lists: walking a big folder takes seconds.
    private func inSheet(_ id: String) -> AXElement? {
        guard let sheet else { return nil }
        var queue = [sheet], next = 0
        while next < queue.count {
            let e = queue[next]; next += 1
            if e.identifier == id { return e }
            if ["AXOutline", "AXTable", "AXBrowser", "AXList"].contains(e.role) { continue }
            queue += (e.attribute("AXChildren") as? [AXUIElement] ?? []).map(AXElement.init)
        }
        return nil
    }
    private func wait(_ seconds: Double, _ ready: () -> Bool) throws -> Bool {
        let end = now() + seconds
        while !ready() { if now() >= end { return false }; try sleep(0.12) }
        return true
    }
    private func cancelSheet() {
        for _ in 0..<4 where sheet != nil {
            if let go = inSheet("GoToWindow") { AXUIElementPerformAction(go.ref, "AXCancel" as CFString) }
            inSheet("CancelButton")?.press()
            Thread.sleep(forTimeInterval: 0.4)
        }
    }

    /// Uses "Go to folder" in the system file dialog. Every field is matched by its exact identifier.
    public func attach(_ file: URL, using button: Element) throws {
        guard sheet == nil else { throw MuseError(.unrecognized, "w Muse jest już otwarte okno dialogowe") }
        var done = false
        defer { if !done { cancelSheet() } }
        func fail(_ what: String) -> MuseError { MuseError(.unrecognized, "załącznik \(file.lastPathComponent): \(what)") }

        button.press()
        guard try wait(5, { inSheet("OKButton") != nil }) else { throw fail("okno wyboru pliku się nie otworzyło") }
        try sleep(0.4)
        var service: pid_t?
        // Several panel services may run; only the one behind this dialog reacts, and it can miss the first try.
        for _ in 0..<3 where service == nil {
            for p in NSWorkspace.shared.runningApplications where p.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService" {
                key(5, [.maskCommand, .maskShift], to: p.processIdentifier)
                if try wait(1.5, { inSheet("PathTextField") != nil }) { service = p.processIdentifier; break }
            }
        }
        guard let service, let field = inSheet("PathTextField") else { throw fail("nie widzę pola ścieżki") }
        field.set(file.path)
        guard field.value == file.path else { throw fail("nie udało się wpisać ścieżki") }
        // The dialog resolves the path on its own schedule and ignores Return until then.
        var closed = false
        for _ in 0..<5 where !closed {
            try sleep(0.5)
            key(36, to: service)
            closed = try wait(1.2, { inSheet("GoToWindow") == nil })
        }
        guard closed else { throw fail("okno plików nie przyjęło ścieżki") }
        let selected = { [self] in
            let rows = inSheet("ListView")?.attribute("AXSelectedRows") as? [AXUIElement] ?? []
            return rows.count == 1 && AXElement(ref: rows[0]).first { $0.value == file.lastPathComponent } != nil
        }
        for _ in 0..<4 where sheet != nil {
            guard try wait(4, { selected() && inSheet("OKButton")?.enabled == true }) else { throw fail("zaznaczony plik się nie zgadza") }
            inSheet("OKButton")?.press()
            _ = try wait(2.5, { sheet == nil })
        }
        guard sheet == nil else { throw fail("okno wyboru pliku się nie zamknęło") }
        done = true
    }
}
