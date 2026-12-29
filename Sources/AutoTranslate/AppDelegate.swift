import AppKit
import Carbon
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let settings = Settings.shared
    let corrector = Corrector()
    let snippets = SnippetController()
    let keys = KeyMonitor()

    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var permissionTimer: Timer?
    private var busy = false
    private var cancellables = Set<AnyCancellable>()
    private var menuTargetApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        corrector.onBusyChange = { [weak self] b in self?.busy = b; self?.updateIcon() }
        corrector.isBlocked = { [weak self] in self?.snippets.isVisible ?? false }
        corrector.onEngineUsed = { [weak self] name in self?.warnIfOffline(name) }
        keys.handler = { [weak self] type, event in self?.handle(type, event) ?? false }

        settings.objectWillChange
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }
            .store(in: &cancellables)

        let hk = HotKeys.shared
        hk.register(keyCode: kVK_ANSI_T, modifiers: HotKeys.ctrlOpt) { [weak self] in self?.toggleTranslate() }
        hk.register(keyCode: kVK_ANSI_C, modifiers: HotKeys.ctrlOpt) { [weak self] in self?.toggleCorrection() }
        hk.register(keyCode: kVK_ANSI_X, modifiers: HotKeys.ctrlOpt) { [weak self] in self?.corrector.processNow() }
        hk.register(keyCode: kVK_ANSI_Z, modifiers: HotKeys.ctrlOpt) { [weak self] in self?.corrector.undoLast() }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)

        startWhenTrusted()
        Warmup.start()
        AutoTranslateGuideController.shared.showIfFirstLaunch()
    }

    // MARK: Разрешения

    private func startWhenTrusted() {
        if AX.isTrusted(prompt: true), keys.start() { updateIcon(); return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if AX.isTrusted(prompt: false), self.keys.start() {
                t.invalidate()
                self.updateIcon()
            }
        }
    }

    @objc private func appActivated(_ n: Notification) {
        snippets.hide()
        corrector.cancel()
        if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            AX.enableAccessibility(for: app)
        }
    }

    /// Один раз объясняем, почему знаки препинания ставятся «попроще».
    private func warnIfOffline(_ engine: String) {
        guard engine == "macOS", !UserDefaults.standard.bool(forKey: "warnedOffline") else { return }
        UserDefaults.standard.set(true, forKey: "warnedOffline")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            let a = NSAlert()
            a.messageText = "Работает упрощённый офлайн-режим"
            a.informativeText = "Облако и Ollama недоступны, поэтому текст исправляет встроенная проверка macOS: опечатки и основные знаки препинания по правилам. Для умной пунктуации и хорошего перевода вставь API-ключ Claude или OpenAI (Настройки → Движок) либо запусти Ollama."
            a.addButton(withTitle: "Открыть настройки")
            a.addButton(withTitle: "Позже")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() == .alertFirstButtonReturn { self?.openSettings() }
        }
    }

    // MARK: Клавиатура

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .leftMouseDown || type == .rightMouseDown {
            let inPanel = snippets.isVisible && snippets.panelFrame.contains(NSEvent.mouseLocation)
            if !inPanel {
                snippets.hide()
                corrector.cancel()
            }
            return false
        }
        guard type == .keyDown else { return false }

        let code = Int(e.getIntegerValueField(.keyboardEventKeycode))
        let flags = e.flags
        let mods: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]

        if snippets.isVisible {
            if code == kVK_Tab && flags.intersection(mods).isEmpty, snippets.acceptFirst() { return true }
            if code == kVK_Escape { snippets.hide(); return true }
        }
        if flags.contains(.maskCommand) || flags.contains(.maskControl) { return false }

        switch code {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            corrector.cancel()
            snippets.hide()
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_Escape, kVK_Tab:
            snippets.hide()
        default:
            corrector.userTyped()
            snippets.userTyped()
        }
        return false
    }

    // MARK: Режимы

    @objc func toggleTranslate() { settings.translateMode.toggle() }
    @objc func toggleCorrection() { settings.correctionEnabled.toggle() }
    @objc func toggleSnippets() { settings.snippetsEnabled.toggle() }
    @objc func processNow() { corrector.processNow() }
    @objc func undoLast() { corrector.undoLast() }

    @objc func toggleExcludeApp() {
        guard let bid = menuTargetApp?.bundleIdentifier else { return }
        if let i = settings.excludedApps.firstIndex(of: bid) {
            settings.excludedApps.remove(at: i)
        } else {
            settings.excludedApps.append(bid)
        }
    }

    @objc func openAccessibilitySettings() {
        _ = AX.isTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func updateIcon() {
        guard let b = statusItem?.button else { return }
        let symbol: String
        var title = ""
        if !AX.isTrusted(prompt: false) || !keys.isRunning {
            symbol = "exclamationmark.triangle"
        } else if busy {
            symbol = "ellipsis.circle"
        } else if settings.translateMode {
            symbol = "globe"
            title = " " + settings.targetLanguage.uppercased()
        } else if settings.correctionEnabled {
            symbol = "text.badge.checkmark"
        } else {
            symbol = "pause.circle"
        }
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "AutoTranslate")
        img?.isTemplate = true
        b.image = img
        b.imagePosition = .imageLeading
        b.title = title
    }

    // MARK: Меню

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menuTargetApp = NSWorkspace.shared.frontmostApplication

        if !AX.isTrusted(prompt: false) {
            let warn = NSMenuItem(title: "⚠︎ Дай доступ: Универсальный доступ…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
            menu.addItem(.separator())
        }

        menu.addItem(item("Исправлять текст", #selector(toggleCorrection), on: settings.correctionEnabled, key: "c"))
        menu.addItem(item("Переводить RU → \(settings.targetLanguage.uppercased())", #selector(toggleTranslate),
                          on: settings.translateMode, key: "t"))
        menu.addItem(item("Подсказки автозамены", #selector(toggleSnippets), on: settings.snippetsEnabled))
        menu.addItem(.separator())
        menu.addItem(item("Обработать сейчас", #selector(processNow), key: "x"))
        menu.addItem(item("Вернуть оригинал", #selector(undoLast), key: "z"))
        menu.addItem(.separator())

        if let app = menuTargetApp, let bid = app.bundleIdentifier, app.processIdentifier != getpid() {
            let name = app.localizedName ?? bid
            menu.addItem(item("Не работать в «\(name)»", #selector(toggleExcludeApp),
                              on: settings.excludedApps.contains(bid)))
        }

        let r = corrector.router
        let speed = r.lastLatency > 0 ? String(format: " · %.1f с", r.lastLatency) : ""
        let info = NSMenuItem(title: "Движок: \(r.lastEngine)\(speed)", action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        if corrector.router.lastEngine == "macOS" {
            let hint = NSMenuItem(title: "Офлайн: пунктуация упрощённая — добавь API-ключ", action: #selector(openSettings), keyEquivalent: "")
            hint.target = self
            menu.addItem(hint)
        }
        if let err = corrector.lastError {
            let e = NSMenuItem(title: "Ошибка: \(err.prefix(70))", action: nil, keyEquivalent: "")
            e.isEnabled = false
            menu.addItem(e)
        }

        menu.addItem(.separator())
        menu.addItem(item("Инструкция…", #selector(openGuide)))
        menu.addItem(item("Настройки…", #selector(openSettings), key: ","))
        let quit = NSMenuItem(title: "Выход", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func item(_ title: String, _ action: Selector, on: Bool? = nil, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        if !key.isEmpty && key != "," { i.keyEquivalentModifierMask = [.control, .option] }
        if let on { i.state = on ? .on : .off }
        return i
    }

    @objc func openGuide() {
        AutoTranslateGuideController.shared.show()
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, store: SnippetStore.shared, router: corrector.router)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "AutoTranslate — настройки"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Меню «Правка» нужно, чтобы в окне настроек работали ⌘C / ⌘V / ⌘A.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Выход", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выделить всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }
}
