import Cocoa

/// A black strip laid over a page: either "Question? [Yes] [No]" (cancels itself after a few
/// seconds) or a short message. Used by Stats (compact) and the mascot page (stop).
final class ConfirmStrip: NSView {
    private let label = NSTextField(labelWithString: "")
    private lazy var yes = NSButton(title: "Yes", target: self, action: #selector(confirmYes))
    private lazy var no = NSButton(title: "No", target: self, action: #selector(dismiss))
    private var onYes: (() -> Void)?
    private var token = 0

    var isShowing: Bool { !isHidden }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        isHidden = true
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        yes.bezelColor = .systemBlue
        for v in [label, yes, no] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: yes.leadingAnchor, constant: -8),
            no.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            no.centerYAnchor.constraint(equalTo: centerYAnchor),
            no.widthAnchor.constraint(equalToConstant: 64),
            yes.trailingAnchor.constraint(equalTo: no.leadingAnchor, constant: -6),
            yes.centerYAnchor.constraint(equalTo: centerYAnchor),
            yes.widthAnchor.constraint(equalToConstant: 64),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Fills `parent` edge to edge (call once).
    func attach(to parent: NSView) {
        parent.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            topAnchor.constraint(equalTo: parent.topAnchor),
            bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    func ask(_ question: String, seconds: Double = 6, onYes: @escaping () -> Void) {
        self.onYes = onYes
        show(question, buttons: true, seconds: seconds)
    }

    func flash(_ message: String) {
        onYes = nil
        show(message, buttons: false, seconds: 2.5)
    }

    @objc private func confirmYes() {
        let action = onYes
        dismiss()
        action?()
    }

    @objc func dismiss() {
        token += 1
        onYes = nil
        isHidden = true
    }

    private func show(_ text: String, buttons: Bool, seconds: Double) {
        token += 1
        let mine = token
        label.stringValue = text
        yes.isHidden = !buttons
        no.isHidden = !buttons
        isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.token == mine else { return }
            self.dismiss()
        }
    }
}
