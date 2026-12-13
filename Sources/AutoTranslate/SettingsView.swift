import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var store: SnippetStore
    let router: EngineRouter

    var body: some View {
        TabView {
            GeneralTab(settings: settings).tabItem { Text("Основное") }
            EngineTab(settings: settings).tabItem { Text("Движок") }
            SnippetsTab(store: store).tabItem { Text("Автозамена") }
            ExclusionsTab(settings: settings).tabItem { Text("Исключения") }
        }
        .padding()
        .frame(width: 600, height: 480)
    }
}

private struct GeneralTab: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Toggle("Исправлять ошибки и расставлять знаки препинания", isOn: $settings.correctionEnabled)
            Toggle("Режим перевода (русский → выбранный язык)", isOn: $settings.translateMode)
            Picker("Язык перевода", selection: $settings.targetLanguage) {
                ForEach(Languages.all, id: \.code) { Text($0.name.capitalized).tag($0.code) }
            }
            Toggle("Подсказки автозамены («почта» → email)", isOn: $settings.snippetsEnabled)
            Toggle("Исправлять и в однострочных полях (поиск на сайтах, формы)", isOn: $settings.singleLineFields)
            Text("Выключено: работает только в чатах, письмах, заметках. Поиск и формы не трогаются, автозамена работает везде.")
                .font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading) {
                Text("Пауза перед заменой: \(String(format: "%.1f", settings.pauseDelay)) с")
                Slider(value: $settings.pauseDelay, in: 0.6...3.0, step: 0.1)
            }
            Section("Горячие клавиши") {
                Text("⌃⌥T — включить/выключить перевод")
                Text("⌃⌥C — включить/выключить исправление")
                Text("⌃⌥X — обработать текст сейчас, не дожидаясь паузы")
                Text("⌃⌥Z — вернуть исходный текст")
                Text("Tab — выбрать подсказку автозамены, Esc — скрыть")
            }
            .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct EngineTab: View {
    @ObservedObject var settings: Settings
    @State private var keyInput = ""
    @State private var status = ""
    @State private var testing = false

    var body: some View {
        Form {
            Picker("Режим", selection: $settings.engineMode) {
                ForEach(EngineMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("Гибрид: облако → Ollama на этом Mac → встроенное в macOS. Без интернета работает офлайн.")
                .font(.caption).foregroundStyle(.secondary)

            Section("Облако") {
                Picker("Сервис", selection: $settings.provider) {
                    ForEach(CloudProvider.allCases) { Text($0.title).tag($0) }
                }
                HStack {
                    SecureField(settings.apiKey(for: settings.provider).isEmpty ? "API-ключ" : "Ключ сохранён (••••)",
                                text: $keyInput)
                    Button("Сохранить") {
                        settings.setAPIKey(keyInput, for: settings.provider)
                        keyInput = ""
                        status = "Ключ сохранён в Связке ключей"
                    }
                }
                if settings.provider == .anthropic {
                    TextField("Модель", text: $settings.anthropicModel)
                } else {
                    TextField("Модель", text: $settings.openaiModel)
                }
            }

            Section("Офлайн") {
                TextField("Модель Ollama", text: $settings.ollamaModel)
                Text("Установи Ollama и выполни: ollama pull \(settings.ollamaModel). Офлайн-перевод macOS: Системные настройки → Основные → Язык и регион → Языки перевода.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Button(testing ? "Проверяю…" : "Проверить") { test() }.disabled(testing)
                Text(status).font(.caption).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }

    private func test() {
        testing = true
        status = ""
        let cfg = EngineRouter().snapshot()
        Task {
            let text = "привет как дела я седня не смогу прийти давай завтра"
            let msg: String
            do {
                let (c, e1) = try await EngineRouter.run(text, kind: .correct, cfg: cfg)
                let (t, e2) = try await EngineRouter.run(text, kind: .translate, cfg: cfg)
                msg = "✓ [\(e1)] \(c)\n✓ [\(e2)] \(t)"
            } catch {
                msg = "✗ \(error.localizedDescription)"
            }
            await MainActor.run { status = msg; testing = false }
        }
    }
}

private struct SnippetsTab: View {
    @ObservedObject var store: SnippetStore
    @State private var selection: Snippet.ID?

    var body: some View {
        VStack(alignment: .leading) {
            Text("Пишешь слово слева — появляется подсказка, клик или Tab заменяет его на текст справа.")
                .font(.caption).foregroundStyle(.secondary)
            List(selection: $selection) {
                ForEach($store.items) { $item in
                    HStack {
                        TextField("слово", text: $item.trigger).frame(width: 130)
                        TextField("на что заменить", text: $item.value)
                    }
                    .tag(item.id)
                }
            }
            HStack {
                Button("Добавить") {
                    let s = Snippet(trigger: "", value: "")
                    store.items.append(s)
                    selection = s.id
                }
                Button("Удалить выбранное") {
                    guard let id = selection else { return }
                    selection = nil
                    DispatchQueue.main.async { store.items.removeAll { $0.id == id } }
                }
                .disabled(selection == nil)
            }
        }
    }
}

private struct ExclusionsTab: View {
    @ObservedObject var settings: Settings
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading) {
            Text("В этих приложениях исправление, перевод и подсказки не работают.")
                .font(.caption).foregroundStyle(.secondary)
            List(selection: $selection) {
                ForEach(settings.excludedApps, id: \.self) { bid in
                    Text(appName(bid)).tag(bid)
                }
            }
            HStack {
                Button("Добавить приложение…") { addApp() }
                Button("Убрать") {
                    guard let s = selection else { return }
                    selection = nil
                    settings.excludedApps.removeAll { $0 == s }
                }
                .disabled(selection == nil)
            }
        }
    }

    private func appName(_ bid: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            return url.deletingPathExtension().lastPathComponent + "  (\(bid))"
        }
        return bid
    }

    private func addApp() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for url in p.urls {
            if let bid = Bundle(url: url)?.bundleIdentifier, !settings.excludedApps.contains(bid) {
                settings.excludedApps.append(bid)
            }
        }
    }
}
