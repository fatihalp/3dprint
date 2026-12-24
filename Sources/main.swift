import AppKit

if CommandLine.arguments.contains("--mcp") {
    Task {
        await MCPServer(bridge: PrinterBridge(), prefersApp: !PrinterSettingsStore.hasEnvironmentOverrides).run()
        exit(0)
    }
    dispatchMain()
} else {
    MainActor.assumeIsolated {
        let delegate = AppDelegate()
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}
