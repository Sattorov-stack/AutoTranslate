import AppKit

struct Snippet: Codable, Identifiable, Hashable {
    var id = UUID()
    var trigger: String
    var value: String
}

/// Список автозамен. Хранится в ~/Library/Application Support/AutoTranslate/snippets.json
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()
    @Published var items: [Snippet] = [] { didSet { save() } }
    private let url: URL

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AutoTranslate", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("snippets.json")
        if let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([Snippet].self, from: data) {
            items = list
        } else {
            items = [
                Snippet(trigger: "почта", value: "you@example.com"),
                Snippet(trigger: "email", value: "you@example.com"),
                Snippet(trigger: "телефон", value: "+7 (000) 000-00-00"),
                Snippet(trigger: "адрес", value: "Укажи свой адрес в настройках"),
            ]
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(items) { try? data.write(to: url, options: .atomic) }
    }

    func matches(_ word: String) -> [Snippet] {
        let w = word.lowercased()
        guard w.count >= 2 else { return [] }
        let found = items.filter {
            let t = $0.trigger.lowercased().trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !$0.value.isEmpty else { return false }
            return t == w || (w.count >= 3 && t.hasPrefix(w))
        }
        return Array(found.prefix(6))
    }
}

/// Панель, которая не забирает фокус у поля ввода.
final class NonKeyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class SuggestionRow: NSView {
    private let action: () -> Void

    init(snippet: Snippet, hint: String?, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5

        let title = NSTextField(labelWithString: snippet.value)
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        let sub = NSTextField(labelWithString: snippet.trigger + (hint.map { "  ·  \($0)" } ?? ""))
        sub.font = .systemFont(ofSize: 10)
        sub.textColor = .secondaryLabelColor

        let v = NSStackView(views: [title, sub])
        v.orientation = .vertical
        v.alignment = .leading
        v.spacing = 0
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            v.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            v.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: SuggestionRow.height),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    static let height: CGFloat = 34

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }
    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
    }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }
    override func mouseDown(with event: NSEvent) { action() }
}

/// Подсказки автозамены рядом с курсором: «почта» → твой email.
final class SnippetController {
    let store = SnippetStore.shared
    private let panel: NonKeyPanel
    private let stack = NSStackView()
    private var current: (word: String, items: [Snippet])?
    private var pending: DispatchWorkItem?

    var isVisible: Bool { panel.isVisible }
    var panelFrame: NSRect { panel.frame }

    init() {
        panel = NonKeyPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 40),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 8
        effect.layer?.masksToBounds = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
    }

    func userTyped() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.check() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    func hide() {
        pending?.cancel()
        if panel.isVisible { panel.orderOut(nil) }
        current = nil
    }

    private func check() {
        let settings = Settings.shared
        guard settings.snippetsEnabled, !store.items.isEmpty,
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              !settings.excludedApps.contains(app.bundleIdentifier ?? ""),
              let el = AX.focusedElement(), !AX.isSecure(el),
              let value = AX.value(el), let caret = AX.selectedRange(el), caret.length == 0
        else { hide(); return }

        let ns = value as NSString
        let r = TextUtil.wordBefore(in: ns, at: caret.location)
        guard r.length >= 2 else { hide(); return }
        let word = ns.substring(with: r)
        let found = store.matches(word)
        guard !found.isEmpty else { hide(); return }
        current = (word, found)
        show(found, anchor: anchorRect(el: el, caret: caret.location))
    }

    private func anchorRect(el: AXUIElement, caret: Int) -> NSRect {
        let r = caret > 0 ? NSRange(location: caret - 1, length: 1) : NSRange(location: 0, length: 0)
        if let rect = AX.bounds(el, range: r) { return AX.toCocoa(rect) }
        if let f = AX.frame(el) {
            let c = AX.toCocoa(f)
            return NSRect(x: c.minX + 8, y: c.minY, width: 1, height: 1)
        }
        let m = NSEvent.mouseLocation
        return NSRect(x: m.x, y: m.y - 16, width: 1, height: 16)
    }

    private func show(_ items: [Snippet], anchor: NSRect) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, s) in items.enumerated() {
            let row = SuggestionRow(snippet: s, hint: i == 0 ? "Tab" : nil) { [weak self] in self?.pick(s) }
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12).isActive = true
        }
        let n = CGFloat(items.count)
        let h = n * SuggestionRow.height + (n - 1) * 2 + 12
        let longest = items.map { ($0.value as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width }.max() ?? 200
        let w = min(440, max(200, longest + 36))

        var origin = NSPoint(x: anchor.minX, y: anchor.minY - h - 4)
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            if origin.y < vf.minY { origin.y = anchor.maxY + 4 }            // не влезает снизу — показываем сверху
            origin.x = min(max(origin.x, vf.minX), vf.maxX - w)
        }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: w, height: h)), display: true)
        panel.orderFrontRegardless()
    }

    /// Tab — выбрать первую подсказку.
    func acceptFirst() -> Bool {
        guard let first = current?.items.first else { return false }
        pick(first)
        return true
    }

    func pick(_ s: Snippet) {
        guard let c = current else { return }
        hide()
        guard let el = AX.focusedElement(), let value = AX.value(el), let caret = AX.selectedRange(el) else {
            return
        }
        let ns = value as NSString
        let r = TextUtil.wordBefore(in: ns, at: caret.location)
        let word = r.length > 0 ? ns.substring(with: r) : ""
        guard word.lowercased() == c.word.lowercased() else { return }

        switch Replacer.replace(in: el, range: r, with: s.value, expectedOld: word, allowSelectAll: false) {
        case .ax:
            AX.setSelectedRange(el, NSRange(location: r.location + (s.value as NSString).length, length: 0))
        case .paste:
            break
        case .failed:
            Replacer.backspaceAndPaste(count: word.count, text: s.value)
        }
    }
}
