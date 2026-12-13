import AppKit

if CommandLine.arguments.contains("--selftest") {
    Task {
        let ok = await SelfTest.run(engines: !CommandLine.arguments.contains("--offline"))
        exit(ok ? 0 : 1)
    }
    dispatchMain()
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.accessory)   // только иконка в строке меню, без Dock
app.run()
