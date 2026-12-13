import AppKit
import ApplicationServices

/// Обёртки над Accessibility API: чтение и замена текста в поле ввода любого приложения.
enum AX {
    static func isTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func focusedElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.5)
        guard let v = attr(sys, kAXFocusedUIElementAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    static func string(_ el: AXUIElement, _ name: String) -> String? { attr(el, name) as? String }

    static func value(_ el: AXUIElement) -> String? { string(el, kAXValueAttribute) }

    /// Поле поиска (в браузерах — <input type="search">, в приложениях — NSSearchField).
    static func isSearchField(_ el: AXUIElement) -> Bool {
        string(el, kAXSubroleAttribute) == "AXSearchField" || string(el, kAXRoleAttribute) == "AXSearchField"
    }

    /// Однострочное поле: формы, поиск, адресная строка. Многострочное — чаты, письма, заметки.
    static func isSingleLine(_ el: AXUIElement) -> Bool {
        let role = string(el, kAXRoleAttribute) ?? ""
        return role == kAXTextFieldRole || role == kAXComboBoxRole || role == "AXSearchField"
    }

    static let browsers: Set<String> = [
        "org.mozilla.firefox", "com.google.Chrome", "com.apple.Safari", "com.brave.Browser",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "com.yandex.desktop.yandex-browser",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "app.zen-browser.zen",
    ]

    /// Поле на веб-странице: там «заменить выделенное» через AX работает ненадёжно
    /// (браузер может вставить текст рядом вместо замены) — используем только вставку из буфера.
    static func isWebField(_ el: AXUIElement) -> Bool {
        if attr(el, "AXDOMIdentifier") != nil || attr(el, "AXDOMClassList") != nil { return true }
        let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        return browsers.contains(bid)
    }

    static func describe(_ el: AXUIElement) -> String {
        let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        return "\(bid) role=\(string(el, kAXRoleAttribute) ?? "-") sub=\(string(el, kAXSubroleAttribute) ?? "-") web=\(isWebField(el))"
    }

    static func isSecure(_ el: AXUIElement) -> Bool {
        string(el, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
            || string(el, kAXRoleAttribute) == "AXSecureTextField"
    }

    static func selectedRange(_ el: AXUIElement) -> NSRange? {
        guard let v = attr(el, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        guard AXValueGetValue(v as! AXValue, .cfRange, &r) else { return nil }
        return NSRange(location: r.location, length: r.length)
    }

    @discardableResult
    static func setSelectedRange(_ el: AXUIElement, _ range: NSRange) -> Bool {
        var r = CFRange(location: range.location, length: range.length)
        guard let v = AXValueCreate(.cfRange, &r) else { return false }
        return AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, v) == .success
    }

    static func setSelectedText(_ el: AXUIElement, _ s: String) -> Bool {
        AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, s as CFString) == .success
    }

    /// Прямоугольник символа на экране (координаты AX: начало в левом верхнем углу главного экрана).
    static func bounds(_ el: AXUIElement, range: NSRange) -> CGRect? {
        var cf = CFRange(location: range.location, length: range.length)
        guard let rv = AXValueCreate(.cfRange, &cf) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, rv, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(out as! AXValue, .cgRect, &rect), rect.height > 0 else { return nil }
        return rect
    }

    /// Рамка самого элемента (запасной вариант, если позицию курсора узнать нельзя).
    static func frame(_ el: AXUIElement) -> CGRect? {
        guard let p = attr(el, kAXPositionAttribute), let s = attr(el, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    /// Включает доступность в Electron/Chromium-приложениях (Slack, Discord, Chrome и т.п.).
    static func enableAccessibility(for app: NSRunningApplication) {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let chromium: Set<String> = [
            "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
            "company.thebrowser.Browser", "com.yandex.desktop.yandex-browser",
            "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        ]
        if let bid = app.bundleIdentifier, chromium.contains(bid) {
            AXUIElementSetAttributeValue(el, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    /// Перевод AX-координат (верх-лево) в координаты Cocoa (низ-лево).
    static func toCocoa(_ rect: CGRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: h - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Работа с текстом в координатах UTF-16 (как в AX).
enum TextUtil {
    static func paragraphRange(in ns: NSString, at loc: Int) -> NSRange {
        let r = ns.paragraphRange(for: NSRange(location: min(loc, ns.length), length: 0))
        var len = r.length
        while len > 0 {
            let c = ns.character(at: r.location + len - 1)
            if c == 10 || c == 13 || c == 0x2028 || c == 0x2029 { len -= 1 } else { break }
        }
        return NSRange(location: r.location, length: len)
    }

    static func isParagraphEnd(_ ns: NSString, _ loc: Int) -> Bool {
        if loc >= ns.length { return true }
        let c = ns.character(at: loc)
        return c == 10 || c == 13 || c == 0x2028 || c == 0x2029
    }

    static func splitWhitespace(_ s: String) -> (lead: String, core: String, trail: String) {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let r = s.range(of: trimmed) else { return (s, "", "") }
        return (String(s[..<r.lowerBound]), trimmed, String(s[r.upperBound...]))
    }

    static func containsCyrillic(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    /// Слово прямо перед курсором (буквы, цифры, _).
    static func wordBefore(in ns: NSString, at loc: Int) -> NSRange {
        var i = min(loc, ns.length)
        let end = i
        while i > 0 {
            let c = ns.character(at: i - 1)
            guard let u = UnicodeScalar(c), CharacterSet.alphanumerics.contains(u) || c == 95 else { break }
            i -= 1
        }
        return NSRange(location: i, length: end - i)
    }
}

/// Синтетические нажатия клавиш. Помечаются тегом, чтобы наш перехватчик их игнорировал.
enum Keys {
    static let tag: Int64 = 0x4154_5254

    static func press(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: tag)
            e.post(tap: .cghidEventTap)
        }
    }
}

enum ReplaceResult { case ax, paste, failed }

/// Журнал замен: ~/Library/Logs/AutoTranslate.log — чтобы разбирать случаи «заменил не так».
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/AutoTranslate.log")

    static func write(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = "\(f.string(from: Date()))  \(line)\n"
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int, size > 1_000_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(text.utf8))
            try? h.close()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func short(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\n", with: "⏎")
        return one.count > 80 ? String(one.prefix(80)) + "…" : one
    }
}

/// Замена куска текста в поле: сначала через AX, потом через буфер обмена.
enum Replacer {
    static func replace(in el: AXUIElement, range: NSRange, with text: String,
                        expectedOld: String, allowSelectAll: Bool) -> ReplaceResult {
        let before = AX.value(el) ?? ""
        let web = AX.isWebField(el)

        // 1) Нативно через Accessibility (не для веб-страниц)
        if !web, AX.setSelectedRange(el, range), AX.setSelectedText(el, text) {
            if verify(el, location: range.location, text: text) { return .ax }
            // Приложение вставило текст не туда (рядом, а не вместо) — откатываем, иначе будет дубль
            if let now = AX.value(el), now != before {
                let restored = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, before as CFString) == .success
                    && AX.value(el) == before
                Log.write("AX-замена сработала криво (\(AX.describe(el))), откат: \(restored ? "ok" : "НЕ УДАЛСЯ")")
                guard restored else { return .failed }
            }
        }
        // Дальше работаем, только если исходный текст на своём месте
        guard let str = AX.value(el) else { return .failed }
        let v = str as NSString
        guard range.location + range.length <= v.length,
              v.substring(with: range) == expectedOld else { return .failed }

        // 2) Выделить диапазон и вставить из буфера
        if AX.setSelectedRange(el, range), let sel = AX.selectedRange(el),
           sel.location == range.location, sel.length == range.length {
            paste(text)
            return .paste
        }
        // 3) Чат-поле, где весь текст — это наш абзац: ⌘A + вставка
        if allowSelectAll && range.location == 0 && range.length == v.length {
            Keys.press(0, flags: .maskCommand) // A
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { paste(text) }
            return .paste
        }
        return .failed
    }

    /// Последний запасной путь: стереть N символов Backspace и вставить.
    static func backspaceAndPaste(count: Int, text: String) {
        for _ in 0..<count { Keys.press(51) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { paste(text) }
    }

    private static func verify(_ el: AXUIElement, location: Int, text: String) -> Bool {
        guard let str = AX.value(el) else { return false }
        let v = str as NSString
        let len = (text as NSString).length
        guard location + len <= v.length else { return false }
        return v.substring(with: NSRange(location: location, length: len)) == text
    }

    /// Вставка через буфер обмена с восстановлением его прежнего содержимого.
    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        let saved: [[NSPasteboard.PasteboardType: Data]] = (pb.pasteboardItems ?? []).map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let data = item.data(forType: t) { dict[t] = data } }
            return dict
        }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pb.clearContents()
        pb.writeObjects([item])
        Keys.press(9, flags: .maskCommand) // V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard !saved.isEmpty else { return }
            pb.clearContents()
            let items: [NSPasteboardItem] = saved.map { dict in
                let it = NSPasteboardItem()
                for (t, data) in dict { it.setData(data, forType: t) }
                return it
            }
            pb.writeObjects(items)
        }
    }
}
