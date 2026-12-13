import AppKit

/// Исправление и перевод текста по паузе в наборе.
/// Берёт абзац, где стоит курсор, отправляет движку и подменяет прямо в поле ввода.
final class Corrector {
    let router = EngineRouter()
    var onBusyChange: ((Bool) -> Void)?
    var onEngineUsed: ((String) -> Void)?
    var isBlocked: () -> Bool = { false }
    private(set) var lastError: String?

    private let settings = Settings.shared
    private var timer: Timer?
    private var inFlight = false
    private var lastOutput: String?
    private var undoRecord: (el: AXUIElement, location: Int, newText: String, oldText: String)?

    func userTyped() { schedule(after: settings.pauseDelay) }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }

    func processNow() {
        cancel()
        fire(force: true)
    }

    private func schedule(after delay: Double) {
        cancel()
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.fire(force: false)
        }
    }

    private func fire(force: Bool) {
        guard settings.correctionEnabled || settings.translateMode || force else { return }
        if isBlocked() { schedule(after: 0.8); return }        // открыта подсказка автозамены
        if inFlight { schedule(after: 0.5); return }

        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid() else { return }
        if let bid = app.bundleIdentifier, settings.excludedApps.contains(bid) { return }

        guard let el = AX.focusedElement(), !AX.isSecure(el),
              let value = AX.value(el), let caret = AX.selectedRange(el) else { return }
        // Поиск и формы не трогаем: там важны точные слова (артикулы, бренды), а не запятые
        if AX.isSearchField(el) || (AX.isSingleLine(el) && !settings.singleLineFields && !force) { return }

        let ns = value as NSString
        let caretLoc = min(max(caret.location, 0), ns.length)
        let para = TextUtil.paragraphRange(in: ns, at: caretLoc)
        let original = ns.substring(with: para)
        let parts = TextUtil.splitWhitespace(original)
        let core = parts.core
        guard !core.isEmpty, (core as NSString).length <= 4000,
              core.rangeOfCharacter(from: .letters) != nil else { return }
        if !force, original == lastOutput { return }           // это наш же результат

        let kind: JobKind
        if settings.translateMode && TextUtil.containsCyrillic(core) {
            kind = .translate
        } else if settings.correctionEnabled || force {
            kind = .correct
        } else {
            return
        }

        let wholeField = para.location == 0 && para.length == ns.length
        let cfg = router.snapshot()
        setBusy(true)
        let started = Date()

        Task {
            do {
                let (result, engine) = try await EngineRouter.run(core, kind: kind, cfg: cfg)
                let latency = Date().timeIntervalSince(started)
                await MainActor.run {
                    self.router.noteEngine(engine, latency: latency)
                    self.onEngineUsed?(engine)
                    self.apply(result: result, el: el, para: para, original: original,
                               lead: parts.lead, trail: parts.trail, caretLoc: caretLoc, wholeField: wholeField)
                }
            } catch {
                await MainActor.run {
                    self.setBusy(false)
                    self.lastError = error.localizedDescription
                    NSLog("AutoTranslate: %@", error.localizedDescription)
                }
            }
        }
    }

    private func setBusy(_ b: Bool) {
        inFlight = b
        onBusyChange?(b)
    }

    private func apply(result: String, el: AXUIElement, para: NSRange, original: String,
                       lead: String, trail: String, caretLoc: Int, wholeField: Bool) {
        setBusy(false)
        lastError = nil
        let newPara = lead + result + trail
        guard newPara != original else { lastOutput = original; return }

        // Пока шёл запрос, пользователь мог продолжить печатать или уйти в другое поле
        guard let cur = AX.focusedElement(), CFEqual(cur, el), let value = AX.value(el) else { return }
        let ns = value as NSString
        guard para.location + para.length <= ns.length,
              ns.substring(with: para) == original,
              TextUtil.isParagraphEnd(ns, para.location + para.length) else { return }

        let res = Replacer.replace(in: el, range: para, with: newPara, expectedOld: original,
                                   allowSelectAll: wholeField && ns.length == para.length)
        Log.write("замена \(res) [\(AX.describe(el))] «\(Log.short(original))» → «\(Log.short(newPara))»")
        if res == .paste {
            // Проверка после вставки: не осталось ли рядом старого текста (дубль)
            let expected = newPara
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard let v = AX.value(el) else { return }
                if v.contains(expected) && v.contains(original) && original != expected && !expected.contains(original) {
                    Log.write("ВНИМАНИЕ: дубль после вставки [\(AX.describe(el))] value=«\(Log.short(v))»")
                }
            }
        }
        switch res {
        case .failed:
            lastError = "Не удалось заменить текст в этом приложении"
            return
        case .ax:
            // Курсор на то же расстояние от конца абзаца, что и был
            let distFromEnd = max(0, para.location + para.length - caretLoc)
            let newEnd = para.location + (newPara as NSString).length
            AX.setSelectedRange(el, NSRange(location: max(para.location, newEnd - distFromEnd), length: 0))
        case .paste:
            break
        }
        lastOutput = newPara
        undoRecord = (el, para.location, newPara, original)
    }

    /// Вернуть исходный текст последней замены.
    func undoLast() {
        guard let u = undoRecord, let cur = AX.focusedElement(), CFEqual(cur, u.el),
              let value = AX.value(u.el) else { NSSound.beep(); return }
        let ns = value as NSString
        let r = NSRange(location: u.location, length: (u.newText as NSString).length)
        guard r.location + r.length <= ns.length, ns.substring(with: r) == u.newText else { NSSound.beep(); return }
        cancel()
        let res = Replacer.replace(in: u.el, range: r, with: u.oldText, expectedOld: u.newText,
                                   allowSelectAll: r.location == 0 && r.length == ns.length)
        if res != .failed {
            lastOutput = u.oldText   // чтобы не переделать сразу обратно
            undoRecord = nil
        } else {
            NSSound.beep()
        }
    }
}
