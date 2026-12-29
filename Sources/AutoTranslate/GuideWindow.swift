import AppKit
import SwiftUI

struct AutoTranslateGuideView: View {
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.system(size: 32))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AutoTranslate")
                        .font(.title2.bold())
                    Text("Автоисправление текста и мгновенный перевод прямо при наборе")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                row("text.badge.checkmark", .green, "Автоисправление опечаток и пунктуации (⌃⌥C)",
                    "Просто печатай в любом приложении — после паузы AutoTranslate аккуратно исправит ошибки и расставит знаки препинания.")
                row("character.bubble.fill", .blue, "Режим перевода RU → EN и др. (⌃⌥T)",
                    "Пиши по-русски — текст автоматически заменится на готовый перевод прямо в поле ввода.")
                row("bolt.fill", .orange, "Горячие клавиши",
                    "⌃⌥X — обработать текст прямо сейчас · ⌃⌥Z — вернуть исходный текст до замены.")
                row("lock.shield.fill", .purple, "Настройка доступа",
                    "Разреши AutoTranslate в «Универсальном доступе» macOS. Меню приложения всегда в верхней строке экрана.")
            }

            Spacer()

            HStack {
                Text("Справка всегда доступна в меню AutoTranslate → «Инструкция…».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Понятно") { onClose() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480, height: 380)
    }

    private func row(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(color).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

final class AutoTranslateGuideController {
    static let shared = AutoTranslateGuideController()
    private var window: NSWindow?
    private let shownKey = "didShowAutoTranslateGuideV1"

    func showIfFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: shownKey) else { return }
        UserDefaults.standard.set(true, forKey: shownKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.show() }
    }

    func show() {
        if window == nil {
            let view = AutoTranslateGuideView { [weak self] in self?.window?.close() }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "AutoTranslate — Инструкция"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }
}
