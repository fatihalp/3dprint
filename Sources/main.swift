import AppKit

if CommandLine.arguments.contains("--mcp") {
    Task {
        await MCPServer().run()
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
