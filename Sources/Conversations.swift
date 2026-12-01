import Cocoa

// MARK: - Conversations (the Touch Bar's 4th page)

struct Conversation: Equatable {
    let id: String        // terminal: Claude Code session id; desktop: the app's "local_..." id
    let title: String
    let project: String
    let cwd: String
    let at: Date
}

enum ConversationCatalog {
    static let limit = 30
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let safeId = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")

    static func isSafeId(_ id: String) -> Bool {
        !id.isEmpty && id.unicodeScalars.allSatisfy { safeId.contains($0) }
    }

    // MARK: Terminal: ~/.claude/projects/<project>/<id>.jsonl started from the CLI

    private struct Parsed { let cli: Bool; let title: String; let cwd: String }
    /// Transcripts already read, by path, kept until the file changes (some are several MB).
    private static var cache: [String: (mtime: Date, parsed: Parsed)] = [:]
    private static let cacheLock = NSLock()

    static func terminal() -> [Conversation] {
        let root = home.appendingPathComponent(".claude/projects")
        let fm = FileManager.default
        let projects = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let files: [(url: URL, mtime: Date)] = projects.flatMap { dir in
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { $0.pathExtension == "jsonl" }
                .compactMap { url in
                    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (url, $0) }
                }
        }
        var out: [Conversation] = []
        for f in files.sorted(by: { $0.mtime > $1.mtime }) where out.count < limit {
            let id = f.url.deletingPathExtension().lastPathComponent
            guard isSafeId(id), let p = parsed(f.url, mtime: f.mtime), p.cli else { continue }
            out.append(Conversation(id: id, title: p.title, project: (p.cwd as NSString).lastPathComponent,
                                    cwd: p.cwd, at: f.mtime))
        }
        return out
    }

    private static func parsed(_ url: URL, mtime: Date) -> Parsed? {
        cacheLock.lock()
        if let c = cache[url.path], c.mtime == mtime { cacheLock.unlock(); return c.parsed }
        cacheLock.unlock()
        guard let p = parse(url) else { return nil }
        cacheLock.lock()
        cache[url.path] = (mtime, p)
        cacheLock.unlock()
        return p
    }

    /// Reads only the first 64 KB to tell CLI from desktop sessions; the whole file only for CLI ones.
    private static func parse(_ url: URL) -> Parsed? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 64 * 1024)) ?? Data()
        let entry = jsonLines(head).lazy.compactMap { $0["entrypoint"] as? String }.first
        guard entry == "cli" else { return Parsed(cli: false, title: "", cwd: "") }
        guard let all = try? Data(contentsOf: url) else { return nil }
        var custom = "", ai = "", firstPrompt = "", cwd = ""
        for o in jsonLines(all) {
            if cwd.isEmpty, let c = o["cwd"] as? String { cwd = c }
            switch o["type"] as? String {
            case "custom-title": custom = o["customTitle"] as? String ?? custom
            case "ai-title": ai = o["aiTitle"] as? String ?? ai
            case "user" where firstPrompt.isEmpty && o["isMeta"] as? Bool != true:
                firstPrompt = promptText(o["message"])
            default: break
            }
        }
        let title = [custom, ai, firstPrompt].first { !$0.isEmpty } ?? "Untitled"
        return Parsed(cli: true, title: title, cwd: cwd)
    }

    /// The text you typed: not Claude Code's own <command-...> / <system-reminder> wrappers or
    /// "[Request interrupted by user]" notes.
    private static func promptText(_ message: Any?) -> String {
        let content = (message as? [String: Any])?["content"]
        let text = (content as? String)
            ?? (content as? [[String: Any]])?.first { $0["type"] as? String == "text" }?["text"] as? String
            ?? ""
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("<"), !trimmed.hasPrefix("[Request interrupted") else { return "" }
        return String(trimmed.split(separator: "\n").first ?? "").prefix(40).description
    }

    private static func jsonLines(_ data: Data) -> [[String: Any]] {
        data.split(separator: UInt8(ascii: "\n")).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any]
        }
    }

    // MARK: Desktop: the Claude app's Code sessions (claude-code-sessions/<account>/<org>/local_*.json)

    static func desktop() -> [Conversation] {
        guard let dir = currentDesktopAccountDir() else { return [] }
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("local_") && $0.pathExtension == "json" }
        let all: [Conversation] = files.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  o["isArchived"] as? Bool != true,
                  let id = o["sessionId"] as? String, isSafeId(id) else { return nil }
            let cwd = o["cwd"] as? String ?? ""
            let ms = o["lastActivityAt"] as? Double ?? o["createdAt"] as? Double ?? 0
            let title = (o["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled"
            return Conversation(id: id, title: title, project: (cwd as NSString).lastPathComponent,
                                cwd: cwd, at: Date(timeIntervalSince1970: ms / 1000))
        }
        return Array(all.sorted { $0.at > $1.at }.prefix(limit))
    }

    /// The app keeps one folder per signed-in account; the one written to last is the account in use.
    private static func currentDesktopAccountDir() -> URL? {
        let root = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let fm = FileManager.default
        let dirs = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).flatMap { acct in
            (try? fm.contentsOfDirectory(at: acct, includingPropertiesForKeys: nil)) ?? []
        }
        func newest(_ dir: URL) -> Date {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
                .max() ?? .distantPast
        }
        return dirs.max { newest($0) < newest($1) }
    }
}

// MARK: - The page: a scrollable row of conversations

final class ConversationsPage: NSView, NSScrubberDataSource, NSScrubberFlowLayoutDelegate {
    private let scrubber = NSScrubber()
    private let toastBox = NSView()
    private let toastLabel = NSTextField(labelWithString: "")
    private var toastToken = 0
    private(set) var items: [Conversation] = []
    var onPick: ((Conversation) -> Void)?
    private static let itemId = NSUserInterfaceItemIdentifier("conversation")

    override init(frame: NSRect) {
        super.init(frame: frame)
        scrubber.translatesAutoresizingMaskIntoConstraints = false
        scrubber.dataSource = self
        scrubber.delegate = self
        scrubber.mode = .free
        scrubber.isContinuous = false              // sliding a finger scrolls; only a tap opens
        scrubber.selectionBackgroundStyle = .roundedBackground
        scrubber.showsAdditionalContentIndicators = true
        let layout = NSScrubberFlowLayout()
        layout.itemSpacing = 6
        scrubber.scrubberLayout = layout
        scrubber.register(ConversationItemView.self, forItemIdentifier: Self.itemId)
        addSubview(scrubber)

        toastBox.translatesAutoresizingMaskIntoConstraints = false
        toastBox.wantsLayer = true
        toastBox.layer?.backgroundColor = NSColor.black.cgColor
        toastBox.isHidden = true
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = .systemFont(ofSize: 13, weight: .medium)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastLabel.lineBreakMode = .byTruncatingTail
        toastBox.addSubview(toastLabel)
        addSubview(toastBox)

        NSLayoutConstraint.activate([
            scrubber.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrubber.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrubber.topAnchor.constraint(equalTo: topAnchor),
            scrubber.bottomAnchor.constraint(equalTo: bottomAnchor),
            toastBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            toastBox.trailingAnchor.constraint(equalTo: trailingAnchor),
            toastBox.topAnchor.constraint(equalTo: topAnchor),
            toastBox.bottomAnchor.constraint(equalTo: bottomAnchor),
            toastLabel.leadingAnchor.constraint(equalTo: toastBox.leadingAnchor, constant: 8),
            toastLabel.trailingAnchor.constraint(equalTo: toastBox.trailingAnchor, constant: -8),
            toastLabel.centerYAnchor.constraint(equalTo: toastBox.centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func setItems(_ list: [Conversation], emptyMessage: String) {
        if list.isEmpty { toast(emptyMessage, seconds: 3) }
        guard list != items else { return }
        items = list
        scrubber.reloadData()
        scrubber.scrollItem(at: 0, to: .leading)
    }

    func toast(_ message: String, seconds: Double = 2.2) {
        toastToken += 1
        let token = toastToken
        toastLabel.stringValue = message
        toastBox.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.toastBox.isHidden = true
        }
    }

    func numberOfItems(for scrubber: NSScrubber) -> Int { items.count }

    func scrubber(_ scrubber: NSScrubber, viewForItemAt index: Int) -> NSScrubberItemView {
        let v = scrubber.makeItem(withIdentifier: Self.itemId, owner: nil) as? ConversationItemView ?? ConversationItemView()
        v.conversation = items[index]
        return v
    }

    func scrubber(_ scrubber: NSScrubber, layout: NSScrubberFlowLayout, sizeForItemAt index: Int) -> NSSize {
        NSSize(width: ceil(ConversationItemView.width(of: items[index])), height: 30)
    }

    func scrubber(_ scrubber: NSScrubber, didSelectItemAt index: Int) {
        guard items.indices.contains(index) else { return }
        onPick?(items[index])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { scrubber.selectedIndex = -1 }
    }
}

final class ConversationItemView: NSScrubberItemView {
    var conversation: Conversation? { didSet { needsDisplay = true } }
    private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let metaFont = NSFont.systemFont(ofSize: 11)
    private static let padding: CGFloat = 12
    private static let maxWidth: CGFloat = 280

    static func text(_ c: Conversation) -> NSAttributedString {
        let s = NSMutableAttributedString(string: c.title, attributes: [.font: titleFont, .foregroundColor: NSColor.white])
        let meta = [c.project, age(c.at)].filter { !$0.isEmpty }.joined(separator: " · ")
        s.append(NSAttributedString(string: "  " + meta, attributes: [.font: metaFont, .foregroundColor: NSColor(white: 1, alpha: 0.5)]))
        return s
    }

    static func width(of c: Conversation) -> CGFloat { min(maxWidth, text(c).size().width + padding * 2) }

    static func age(_ d: Date) -> String {
        let m = max(0, Int(Date().timeIntervalSince(d) / 60))
        if m < 60 { return "\(m)m" }
        if m < 24 * 60 { return "\(m / 60)h" }
        return "\(m / 1440)d"
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = conversation else { return }
        NSColor(white: 1, alpha: 0.14).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        let s = Self.text(c)
        let h = s.size().height
        let box = NSRect(x: Self.padding, y: bounds.midY - h / 2, width: bounds.width - Self.padding * 2, height: h)
        s.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
