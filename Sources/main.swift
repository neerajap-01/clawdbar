import Cocoa
import QuartzCore
import IOKit.pwr_mgt

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    private var preview: (mood: Mood, until: Double)?
    var onMoodChange: ((Mood) -> Void)?

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions().map(settleInterrupted)
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else {
                preview = nil
                animStart = now   // a skipped-ahead preview mustn't leave the real idle clock ahead
            }
        }
        setMood(m)
    }

    /// `skip`: start that far into the animation (e.g. straight to roaming); `length`: how long to show it.
    func startPreview(_ m: Mood, skip: Double = 0, length: Double? = nil) {
        preview = (m, CACurrentMediaTime() + (length ?? (m == .done ? 20 : 12)))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
        animStart -= skip
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return out
    }

    /// Esc (from the keyboard or the bar's ■) runs no Claude Code hook, so a session would look busy
    /// until its next prompt. Its transcript records the interrupt: if that's newer than the hook's
    /// last update, the session is idle. (A new prompt updates the hook and it's working again.)
    private func settleInterrupted(_ s: Session) -> Session {
        guard s.state == "working" || s.state == "waiting" else { return s }
        let transcript = meta(s.id).first ?? ""
        guard !transcript.isEmpty, let at = reader.details(transcript: transcript)?.lastInterrupt,
              at.timeIntervalSince1970 >= s.updated else { return s }
        var idle = s
        idle.state = "idle"
        return idle
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?
    /// The session the last details/CONTEXT were read for (what a long-press on CONTEXT compacts).
    var detailSessionId: String? { detailCache?.sid }

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        // Finding the front app's session reads every session's notes, so not on every frame (30/s).
        if let c = detailCache, now - c.at < 0.5 { return (c.details, c.limits) }
        let sid = detailSession?.id
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            }
        }
        var l: Limits?
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        focusApp()?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    /// The hook's notes on a session: transcript, cwd, app, ancestor pids, project, branch, project commands.
    func meta(_ sid: String) -> [String] {
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        return (try? String(contentsOf: url, encoding: .utf8))?.components(separatedBy: "\n") ?? []
    }

    /// The GUI app hosting a session: walk up from its first ancestor still alive, else its bundle id.
    private static func hostApp(_ lines: [String]) -> NSRunningApplication? {
        let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
        if let live = pids.first(where: { kill($0, 0) == 0 }), let app = guiApp(above: live) { return app }
        if lines.count > 2, !lines[2].isEmpty {
            return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
        }
        return nil
    }

    func focusApp() -> NSRunningApplication? {
        if let sid = focusSession?.id, let app = Self.hostApp(meta(sid)) { return app }
        // No session info: fall back to the Claude desktop app if it's open.
        return NSRunningApplication.runningApplications(withBundleIdentifier: CommandCatalog.desktopBundleId).first
    }

    /// Where a slash command should go: the app you're in, if it runs a Claude session (its most
    /// recent one), else the app of the session the bar is about.
    func commandTarget() -> (app: NSRunningApplication?, meta: [String]) {
        if let (s, front) = frontSession() { return (front, meta(s.id)) }
        return (focusApp(), focusSession.map { meta($0.id) } ?? [])
    }

    /// The most recent Claude session running in the app you're in, if it runs one.
    func frontSession() -> (Session, NSRunningApplication)? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        for s in sessions.sorted(by: { $0.updated > $1.updated }) {
            if Self.hostApp(meta(s.id))?.processIdentifier == front.processIdentifier { return (s, front) }
        }
        return nil
    }

    /// The session Stats' CONTEXT and the details are about: the one in the app you're in, so it's the
    /// session /compact would reach; else the session the bar is about.
    var detailSession: Session? { frontSession()?.0 ?? focusSession }

    /// The app running a session, for typing into it (e.g. /compact from Stats).
    func hostApp(of sid: String) -> NSRunningApplication? { Self.hostApp(meta(sid)) }

    /// The working session the mascot page is showing (what its ■ stops); nil while previewing.
    var shownWorkingSession: Session? { preview == nil ? working.max { $0.updated < $1.updated } : nil }

    private var usageCache: (at: Double, usage: AccountUsage?)?
    /// Plan usage from the newest status line snapshot of any session (account-wide).
    func accountUsage() -> AccountUsage? {
        let now = CACurrentMediaTime()
        if let c = usageCache, now - c.at < 2 { return c.usage }
        let u = AccountUsage.latest()
        usageCache = (now, u)
        return u
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    private var extrasCache: (at: Double, sid: String, tokens: Int, agents: Int)?
    /// A working session's tokens this turn and running subagents (read at most twice a second;
    /// the scene is drawn 30 times a second).
    private func extras(_ sid: String) -> (tokens: Int, agents: Int) {
        let now = CACurrentMediaTime()
        if let e = extrasCache, e.sid == sid, now - e.at < 0.5 { return (e.tokens, e.agents) }
        let transcript = meta(sid).first ?? ""
        let tokens = transcript.isEmpty ? 0 : reader.details(transcript: transcript)?.turnOutputTokens ?? 0
        let agentsDir = Self.dir.deletingLastPathComponent().appendingPathComponent("agents/\(sid)")
        // ponytail: a crashed session can leave agent files until its SessionEnd; shown only while working.
        let agents = (try? FileManager.default.contentsOfDirectory(atPath: agentsDir.path))?.count ?? 0
        extrasCache = (now, sid, tokens, agents)
        return (tokens, agents)
    }

    func scene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        switch mood {
        case .idle:
            return Scene(mood: .idle, t: t, title: "Ready", subtitle: "Waiting for your prompt", seed: Int(animStart * 10))
        case .waiting:
            let n = waiting.count
            return Scene(mood: .waiting, t: t, title: "Needs you",
                         subtitle: n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission")
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            let w = working.sorted { $0.updated > $1.updated }
            // Like Claude Code's spinner: "Reading files   (1m 23s · ↓ 4.2k)", then running subagents.
            var sub: String, agents = 0
            if let s = w.first, !isPreview {
                let x = extras(s.id)
                let tokens = x.tokens > 0 ? " · ↓ \(compactTokens(x.tokens))" : ""
                sub = "\(Self.label(for: s.tool))   (\(Self.duration(now - s.workStart))\(tokens))"
                if w.count > 1 { sub += "   \(w.count) sessions" }
                agents = x.agents
            } else {
                sub = "Editing files   (\(Self.duration(t)) · ↓ \(compactTokens(Int(t * 60))))"
                agents = 2
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            return Scene(mood: .working, t: t, title: verb + dots, subtitle: sub, agents: agents)
        case .done:
            var sub = "All finished"
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
            }
            return Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
        }
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Claude Code's own spinner words, only those of similar width (65-86 pt with "..." at the title
    // font), so the subtitle column stays tight: no gap left by one very long word, no tiny ones that
    // look lost. Claude Code doesn't share which word it's showing, so this can't match it turn by turn.
    static let all = [
        "Actioning", "Beaming", "Billowing", "Blanching", "Bloviating", "Boogieing", "Booping", "Brewing",
        "Bunning", "Burrowing", "Cascading", "Churning", "Clauding", "Cogitating", "Cooking", "Crafting",
        "Creating", "Crunching", "Doodling", "Drizzling", "Effecting", "Finagling", "Flowing", "Fluttering",
        "Forming", "Frolicking", "Frosting", "Galloping", "Gitifying", "Grooving", "Gusting", "Hashing",
        "Hatching", "Herding", "Honking", "Ideating", "Imagining", "Incubating", "Inferring", "Infusing",
        "Ionizing", "Julienning", "Kerfuffling", "Kneading", "Leavening", "Levitating", "Marinating",
        "Moseying", "Mustering", "Nebulizing", "Nesting", "Noodling", "Onioning", "Orbiting", "Osmosing",
        "Perusing", "Polishing", "Pollinating", "Pondering", "Pouncing", "Proofing", "Puttering", "Puzzling",
        "Roosting", "Scurrying", "Seasoning", "Simmering", "Sketching", "Slithering", "Spinning", "Sprouting",
        "Stewing", "Swirling", "Swooping", "Tempering", "Thinking", "Tinkering", "Twisting", "Unfurling",
        "Unraveling", "Waddling", "Wandering", "Warping", "Whirring", "Whisking", "Wibbling", "Working",
        "Wrangling",
    ]
}

// MARK: - Views

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Room for the page + the page switcher (136). The 15"/16" Touch Bar has 660 pt for apps; the 13" one
    /// (2008 px, not 2170) less, and the switcher buttons would be dropped if the page didn't shrink.
    /// 13": measured on a Mac14,7, 471 leaves ~20 pt before the Control Strip (431 left a ~64 pt gap).
    /// Override with `defaults write com.touchbarclaude.app pageWidth -float <pt>`.
    static let fullWidth: CGFloat = {
        if let w = UserDefaults.standard.object(forKey: "pageWidth") as? Double, w >= 300 { return CGFloat(w) }
        return smallTouchBar ? 471 : 516
    }()

    /// 13-inch MacBook Pros with a Touch Bar (2016-2022).
    static var smallTouchBar: Bool {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let model = String(cString: buf)
        return ["MacBookPro13,2", "MacBookPro13,1", "MacBookPro14,2", "MacBookPro15,2", "MacBookPro15,4",
                "MacBookPro16,2", "MacBookPro16,3", "MacBookPro17,1", "Mac14,7"].contains(model)
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    /// A touch on a control laid over the page (the ■ stop button, the Yes/No strip) is theirs, not the mascot's.
    private func onOverlay(_ g: NSGestureRecognizer) -> Bool {
        let p = g.location(in: self)
        return subviews.contains { !$0.isHidden && $0.frame.contains(p) }
    }

    /// This view's tap recognizer catches touches before the buttons laid over it get them, so a
    /// tap on one of those buttons is passed on to it here.
    private func button(at g: NSGestureRecognizer) -> NSButton? {
        guard let sv = superview else { return nil }
        var v = hitTest(convert(g.location(in: self), to: sv))
        while let view = v, view !== self {
            if let b = view as? NSButton, !b.isHidden { return b }
            v = view.superview
        }
        return nil
    }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        if let b = button(at: g) { b.performClick(nil); return }
        guard !onOverlay(g) else { return }   // the strip's label: not a mascot tap either
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began, !onOverlay(g) else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onLongPress?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else {
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: compact)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    let navId = NSTouchBarItem.Identifier("com.touchbarclaude.nav")
    var bar: NSTouchBar!
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!

    // Pages: the mascot (status), "/" (slash commands), stats and conversations, switched from the right of the bar.
    enum Page: Int { case status, commands, stats, conversations }
    private(set) var page: Page = .status
    let pageHost = NSView()
    let commandsPage = CommandsPage(frame: .zero)
    let conversationsPage = ConversationsPage(frame: .zero)
    let today = TodayStats()
    var statsView: StatsView!
    var nav: NSSegmentedControl!
    static let navWidth: CGFloat = 136
    static let navIconSize: CGFloat = 14
    // Stop: a red ■ on the mascot page while Claude works; asks, then presses Esc in that session's app.
    var stopButton: NSButton!
    let stopStrip = ConfirmStrip()
    static let terminalBundleId = "com.apple.Terminal"

    /// Press Return after typing a command (off: it's typed and you press Return yourself).
    var runCommands: Bool {
        get { UserDefaults.standard.object(forKey: "runCommands") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "runCommands") }
    }
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the app running Claude. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.setPage(.status)
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }
        setupPages()

        bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [mainId, navId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
            if m == .waiting { self.setPage(.status) }   // Claude needs you: show that, whatever page is up
        }
        model.tick()
        if onlyWithClaude && !ClaudePresence.isRunning() {
            sleep()   // started at login with no Claude around: stay out of sight until one starts
        } else {
            startAnimating()
            showBar()
        }
        watchForClaude()
        startKeepLit()
    }

    // MARK: Only while Claude is running

    /// Show the bar, the Control Strip mascot and the menu bar icon only while the Claude app or
    /// Claude Code in a terminal is running. Otherwise everything is hidden and the animation stops.
    var onlyWithClaude: Bool {
        get { UserDefaults.standard.object(forKey: "onlyWithClaude") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onlyWithClaude") }
    }
    private(set) var asleep = false
    private var goneSince: Double?
    private var presenceTimer: Timer?

    private func watchForClaude() {
        // The Claude app opening or quitting is announced; Claude Code in a terminal is checked every 2 s.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == CommandCatalog.desktopBundleId { self?.checkForClaude() }
            }
        }
        presenceTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkForClaude() }
        RunLoop.main.add(presenceTimer!, forMode: .common)
    }

    private func checkForClaude() {
        if !onlyWithClaude || ClaudePresence.isRunning() {
            goneSince = nil
            if asleep { wake() }
        } else if !asleep {
            // Wait a moment first, so quitting and restarting Claude doesn't make the bar flicker.
            let now = CACurrentMediaTime()
            if let since = goneSince, now - since >= 3 { sleep() } else if goneSince == nil { goneSince = now }
        }
    }

    private func sleep() {
        asleep = true
        goneSince = nil
        PrivateTouchBar.minimize(bar)
        PrivateTouchBar.setControlStripPresence(trayId, false)
        statusItem.isVisible = false
        timer?.invalidate()
        timer = nil
        setPage(.status)
    }

    private func wake() {
        asleep = false
        PrivateTouchBar.setControlStripPresence(trayId, true)
        statusItem.isVisible = true
        model.tick()
        startAnimating()
        showBar()
    }

    private func startAnimating() {
        guard timer == nil else { return }
        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    @objc private func toggleOnlyWithClaude(_ sender: NSMenuItem) {
        onlyWithClaude.toggle()
        sender.state = onlyWithClaude ? .on : .off
        checkForClaude()
    }

    private func frame() {
        model.tick()
        checkScreenshot()
        switch page {
        case .status:
            fullView.needsDisplay = true
            stopButton.isHidden = model.mood != .working || fullView.showingDetails || stopStrip.isShowing
        case .stats:
            today.refresh(ifOlderThan: 15)
            statsView.needsDisplay = true
        case .commands, .conversations: break
        }
        trayView.needsDisplay = true
    }

    // MARK: Pages

    private func setupPages() {
        statsView = StatsView(model: model, today: today)
        statsView.onCompact = { [weak self] sid in self?.compact(sid) }
        commandsPage.onPick = { [weak self] cmd in self?.send(cmd) }
        conversationsPage.onPick = { [weak self] c in self?.open(c) }
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        pageHost.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        pageHost.heightAnchor.constraint(equalToConstant: 30).isActive = true
        for v in [fullView!, commandsPage, statsView!, conversationsPage] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                v.topAnchor.constraint(equalTo: pageHost.topAnchor),
                v.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
            ])
        }

        nav = NSSegmentedControl(labels: ["", "/", "", ""], trackingMode: .selectOne, target: self, action: #selector(navChanged(_:)))
        // Icons a size smaller than the Touch Bar default, so each sits inside its button with some
        // padding, like the system's own controls.
        nav.setImage(Self.menuIcon(size: NSSize(width: 22, height: 15)), forSegment: 0)
        nav.setLabel("/", forSegment: 1)
        for (seg, symbol, fallback) in [(2, "gauge.with.needle", "Stats"), (3, "bubble.left.and.text.bubble.right", "Chats")] {
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: fallback)?
                .withSymbolConfiguration(.init(pointSize: Self.navIconSize, weight: .regular)) {
                nav.setImage(img, forSegment: seg)
            } else {
                nav.setLabel(fallback, forSegment: seg)
            }
        }
        nav.font = .systemFont(ofSize: 15, weight: .semibold)
        for i in 0..<4 { nav.setWidth((Self.navWidth - 8) / 4, forSegment: i) }
        nav.widthAnchor.constraint(equalToConstant: Self.navWidth).isActive = true
        setupStop()
        // Conversations follow the app you're in: refresh when you switch apps while that page is up.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            if self?.page == .conversations { self?.loadConversations() }
        }
        setPage(.status)
    }

    func setPage(_ p: Page) {
        page = p
        fullView.isHidden = p != .status
        commandsPage.isHidden = p != .commands
        statsView.isHidden = p != .stats
        conversationsPage.isHidden = p != .conversations
        nav.selectedSegment = p.rawValue
        switch p {
        case .commands: loadCommands()
        case .stats: today.refresh(ifOlderThan: 5)
        case .conversations: loadConversations()
        case .status: break
        }
    }

    @objc private func navChanged(_ sender: NSSegmentedControl) {
        setPage(Page(rawValue: sender.selectedSegment) ?? .status)
    }

    /// The commands for the session you'd be typing into (its app decides which built-ins apply).
    private func loadCommands() {
        let target = model.commandTarget()
        let desktop = target.app?.bundleIdentifier == CommandCatalog.desktopBundleId
            || (target.meta.count > 2 && target.meta[2] == CommandCatalog.desktopBundleId)
            // No terminal in the VS Code / Cursor extension panel or the Claude app: leave out terminal-only commands.
            || (target.meta.count > 7 && ["claude-vscode", "claude-desktop"].contains(target.meta[7]))
        let project = target.meta.count > 6 ? target.meta[6].split(separator: " ").map(String.init) : []
        commandsPage.setCommands(CommandCatalog.load(desktop: desktop, projectCommands: project))
    }

    /// Types "/name" into the app running Claude (bringing it forward first), and Return if that's on.
    private func send(_ cmd: SlashCommand) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            commandsPage.toast("Allow Touchbar Claude in Settings → Privacy & Security → Accessibility, then tap again", seconds: 5)
            return
        }
        guard let app = model.commandTarget().app else {
            commandsPage.toast("No Claude session found. Start Claude first")
            return
        }
        let text = "/" + cmd.name, run = runCommands
        let name = app.localizedName ?? "Claude"
        whenFront(app, failed: { [weak self] in
            self?.commandsPage.toast("Couldn't bring \(name) to the front. Click it, then tap again")
        }) { [weak self] in
            KeyTyper.type(text, pressReturn: run) {
                self?.commandsPage.toast(run ? "Ran \(text) in \(name)" : "Typed \(text) in \(name). Press Return to run it")
            }
        }
    }

    /// Brings `app` forward and runs `then` only once it's really in front, so keystrokes never land somewhere else.
    private func whenFront(_ app: NSRunningApplication, failed: @escaping () -> Void, then: @escaping () -> Void) {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        }
        func attempt(_ n: Int) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                DispatchQueue.main.asyncAfter(deadline: .now() + (n == 0 ? 0 : 0.15), execute: then)
            } else if n < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            } else {
                failed()
            }
        }
        attempt(0)
    }

    // MARK: Stop (the ■ on the mascot page, then Yes)

    private func setupStop() {
        stopButton = NSButton(title: "Stop", target: self, action: #selector(stopTapped))
        if let img = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: "Stop")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .regular).applying(.init(paletteColors: [.white]))) {
            stopButton.image = img
            stopButton.imagePosition = .imageOnly
        }
        // Drawn as a small red pill (Touch Bar bezels are always full height): a bit shorter than the switcher.
        stopButton.isBordered = false
        stopButton.wantsLayer = true
        stopButton.layer?.backgroundColor = NSColor.systemRed.cgColor
        stopButton.layer?.cornerRadius = 6
        stopButton.isHidden = true
        stopButton.translatesAutoresizingMaskIntoConstraints = false
        fullView.addSubview(stopButton)
        NSLayoutConstraint.activate([
            stopButton.trailingAnchor.constraint(equalTo: fullView.trailingAnchor, constant: -6),
            stopButton.centerYAnchor.constraint(equalTo: fullView.centerYAnchor),
            stopButton.widthAnchor.constraint(equalToConstant: Renderer.stopButtonWidth),
            stopButton.heightAnchor.constraint(equalToConstant: 22),
        ])
        stopStrip.attach(to: fullView)   // added after the button, so it covers it while asking
    }

    @objc private func stopTapped() {
        guard let s = model.shownWorkingSession else { return }
        let lines = model.meta(s.id)
        let project = lines.count > 4 ? lines[4] : ""
        stopStrip.ask(project.isEmpty ? "Stop Claude?" : "Stop Claude in \(project)?") { [weak self] in
            self?.stop(s.id)
        }
    }

    private func stop(_ sid: String) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            stopStrip.flash("Allow Touchbar Claude in Accessibility, then try again")
            return
        }
        guard let app = model.hostApp(of: sid) else {
            stopStrip.flash("Couldn't find the app running that session")
            return
        }
        let name = app.localizedName ?? "Claude"
        whenFront(app, failed: { [weak self] in
            self?.stopStrip.flash("Couldn't bring \(name) to the front")
        }) { [weak self] in
            KeyTyper.press(53, flags: [])   // Esc: interrupts Claude Code
            self?.stopStrip.flash("Stopped in \(name)")
        }
    }

    // MARK: Compact (long-press CONTEXT on the Stats page, then Yes)

    /// Types /compact + Return into the session Stats showed; the outcome is flashed on the Stats page.
    private func compact(_ sid: String) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            statsView.flash("Allow Touchbar Claude in Accessibility, then try again")
            return
        }
        guard let app = model.hostApp(of: sid) else {
            statsView.flash("Couldn't find the app running that session")
            return
        }
        let name = app.localizedName ?? "Claude"
        whenFront(app, failed: { [weak self] in
            self?.statsView.flash("Couldn't bring \(name) to the front")
        }) { [weak self] in
            KeyTyper.type("/compact", pressReturn: true) { self?.statsView.flash("Compacting in \(name)") }
        }
    }

    // MARK: Conversations page

    /// The Claude app's sessions when it's in front; Terminal's when Terminal is; otherwise whichever
    /// app the session the bar is about runs in.
    private var conversationsForDesktop: Bool {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if front == CommandCatalog.desktopBundleId { return true }
        if front == Self.terminalBundleId { return false }
        return model.focusApp()?.bundleIdentifier == CommandCatalog.desktopBundleId
    }

    private func loadConversations() {
        let desktop = conversationsForDesktop
        conversationsDesktop = desktop
        // Reading transcripts can take a moment the first time: off the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let list = desktop ? ConversationCatalog.desktop() : ConversationCatalog.terminal()
            DispatchQueue.main.async {
                self?.conversationsPage.setItems(list, emptyMessage: desktop
                    ? "No Claude Code sessions in the Claude app"
                    : "No Claude Code sessions from Terminal yet")
            }
        }
    }
    private var conversationsDesktop = false

    private func open(_ c: Conversation) {
        if conversationsDesktop {
            guard let url = URL(string: "claude://code/continue?session=\(c.id)") else { return }
            NSWorkspace.shared.open(url)
        } else {
            resumeInTerminal(c)
        }
    }

    /// New Terminal tab (⌘T), then `cd '<folder>' && claude --resume <id>` + Return.
    private func resumeInTerminal(_ c: Conversation) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            conversationsPage.toast("Allow Touchbar Claude in Settings → Privacy & Security → Accessibility, then tap again", seconds: 5)
            return
        }
        guard ConversationCatalog.isSafeId(c.id) else { return }
        let quoted = "'" + c.cwd.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let command = (c.cwd.isEmpty ? "" : "cd \(quoted) && ") + "claude --resume \(c.id)"
        guard let terminal = NSRunningApplication.runningApplications(withBundleIdentifier: Self.terminalBundleId).first else {
            // Not running: launching it opens a fresh window, so no ⌘T.
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.terminalBundleId) else { return }
            NSWorkspace.shared.openApplication(at: appURL, configuration: .init()) { [weak self] app, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    guard let self, let app else { return }
                    self.whenFront(app, failed: {}) { KeyTyper.type(command, pressReturn: true) {} }
                }
            }
            return
        }
        whenFront(terminal, failed: { [weak self] in
            self?.conversationsPage.toast("Couldn't bring Terminal to the front. Click it, then tap again")
        }) { [weak self] in
            KeyTyper.press(17, flags: .maskCommand)   // ⌘T: new tab
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                KeyTyper.type(command, pressReturn: true) { self?.conversationsPage.toast("Resuming \(c.title)") }
            }
        }
    }

    @objc func showBar() {
        guard !asleep else { return }
        PrivateTouchBar.present(bar, trayId: trayId)
    }
    @objc func hideBar() { PrivateTouchBar.minimize(bar) }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case mainId: item.view = pageHost
        case navId: item.view = nav
        default: return nil
        }
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true   // macOS remembers it hidden from the last time Claude wasn't running
        statusItem.button?.image = Self.menuIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        menu.addItem(keepItem)
        let auto = menu.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        let run = menu.addItem(withTitle: "Run slash commands right away", action: #selector(toggleRun(_:)), keyEquivalent: "")
        run.target = self
        run.state = runCommands ? .on : .off
        let only = menu.addItem(withTitle: "Only while Claude is running", action: #selector(toggleOnlyWithClaude(_:)), keyEquivalent: "")
        only.target = self
        only.state = onlyWithClaude ? .on : .off
        let lit = menu.addItem(withTitle: "Keep Touch Bar lit while Claude is open", action: #selector(toggleKeepLit(_:)), keyEquivalent: "")
        lit.target = self
        lit.state = keepLit ? .on : .off
        menu.addItem(.separator())
        let previewMenu = NSMenu()
        for (title, m) in [("Idle", Mood.idle), ("Building", .working), ("Needs you", .waiting), ("Done + flag", .done)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
        }
        for (title, key) in [("Roaming", "roam"), ("Friend visit", "friend")] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
        }
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func toggleRun(_ sender: NSMenuItem) {
        runCommands.toggle()
        sender.state = runCommands ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        showBar()
        setPage(.status)
        switch raw {
        case "roam": model.startPreview(.idle, skip: Roam.startAfter, length: 45)
        case "friend": model.startPreview(.idle, skip: Roam.startAfter + Roam.firstVisit - 3, length: 50)
        default: if let m = Mood(rawValue: raw) { model.startPreview(m) }
        }
    }

    // MARK: Keep the Touch Bar lit

    /// While Claude is open, tell macOS every 30 s that someone is using the Mac, so it doesn't dim and
    /// switch off the Touch Bar. That also keeps the screen from sleeping and the Mac from auto-locking.
    var keepLit: Bool {
        get { UserDefaults.standard.object(forKey: "keepLit") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepLit") }
    }
    private var litTimer: Timer?
    private var activityId: IOPMAssertionID = 0

    private func startKeepLit() {
        litTimer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.declareActivity() }
        RunLoop.main.add(litTimer!, forMode: .common)
        declareActivity()
    }

    private func declareActivity() {
        guard keepLit, !asleep else { return }   // asleep: Claude isn't running
        IOPMAssertionDeclareUserActivity("Touchbar Claude: keep the Touch Bar lit while Claude is open" as CFString,
                                         kIOPMUserActiveLocal, &activityId)
    }

    @objc private func toggleKeepLit(_ sender: NSMenuItem) {
        keepLit.toggle()
        sender.state = keepLit ? .on : .off
        declareActivity()
    }

    private static func menuIcon(size: NSSize = NSSize(width: 26, height: 18)) -> NSImage {
        let img = NSImage(size: size, flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            return true
        }
        return img
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
