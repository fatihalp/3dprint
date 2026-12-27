import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var menuBar: MenuBarController?
    private let client: CC2Client
    private let printer: PrinterViewModel
    private let host: AppHost
    private let bridge: PrinterBridge
    private let camera: CameraViewModel
    private let job: PrintJobViewModel
    private let test: TestPrintViewModel
    private let watch: PrintWatchViewModel
    private let remote: RemoteViewModel
    private let navigation = Navigation()

    override init() {
        let client = CC2Client()
        let printer = PrinterViewModel(client: client)
        self.client = client
        self.printer = printer
        camera = CameraViewModel(printerHost: { printer.settings.ip })
        job = PrintJobViewModel(printer: printer)
        test = TestPrintViewModel(printer: printer, camera: camera)
        watch = PrintWatchViewModel(printer: printer, camera: camera)
        remote = RemoteViewModel(printer: printer, camera: camera, watch: watch)
        host = AppHost(printer: printer, camera: camera, job: job, navigation: navigation)
        bridge = PrinterBridge(sharing: client, host: host)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = MainMenu.make()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "3D Print"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 880, height: 540)
        window.contentView = NSHostingView(rootView: ContentView(camera: camera, printer: printer, job: job, test: test, watch: watch, remote: remote, navigation: navigation))
        window.center()
        window.setFrameAutosaveName("3DPrintMainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window

        printer.onConnected = { [weak camera] in camera?.printerDidConnect() }
        camera.start()
        printer.start()
        watch.start()
        remote.start()
        host.showWindow = { [weak window] in window?.orderFrontRegardless() }
        MCPSocket.serve(with: bridge)
        menuBar = MenuBarController(printer: printer) { [weak self] in self?.showMainWindow() }
        NSApp.activate()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        job.open(url)
        navigation.selectedTab = .print
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        camera.stop()
        job.stop()
        test.cancel()
        watch.stop()
        remote.stop()
        printer.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func showMainWindow() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

enum MainMenu {
    @MainActor
    static func make() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(title: "3D Print", items: [
            item(String(localized: "About 3D Print"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item(String(localized: "Hide 3D Print"), #selector(NSApplication.hide(_:)), key: "h"),
            item(String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option]),
            .separator(),
            item(String(localized: "Quit 3D Print"), #selector(NSApplication.terminate(_:)), key: "q")
        ]))
        main.addItem(submenu(title: String(localized: "Edit"), items: [
            item(String(localized: "Undo"), Selector(("undo:")), key: "z"),
            item(String(localized: "Redo"), Selector(("redo:")), key: "z", modifiers: [.command, .shift]),
            .separator(),
            item(String(localized: "Cut"), #selector(NSText.cut(_:)), key: "x"),
            item(String(localized: "Copy"), #selector(NSText.copy(_:)), key: "c"),
            item(String(localized: "Paste"), #selector(NSText.paste(_:)), key: "v"),
            item(String(localized: "Select All"), #selector(NSText.selectAll(_:)), key: "a")
        ]))
        main.addItem(submenu(title: String(localized: "Window"), items: [
            item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), key: "m"),
            item(String(localized: "Close"), #selector(NSWindow.performClose(_:)), key: "w")
        ]))
        return main
    }

    @MainActor
    private static func submenu(title: String, items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let container = NSMenuItem()
        container.submenu = menu
        return container
    }

    @MainActor
    private static func item(_ title: String, _ action: Selector, key: String = "", modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        return item
    }
}
