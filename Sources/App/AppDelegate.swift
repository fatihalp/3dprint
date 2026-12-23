import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var menuBar: MenuBarController?
    private let printer = PrinterViewModel()
    private let camera: CameraViewModel
    private let upload: UploadViewModel

    override init() {
        let printer = printer
        camera = CameraViewModel(printerHost: { printer.settings.ip })
        upload = UploadViewModel(printer: printer)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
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
        window.contentView = NSHostingView(rootView: ContentView(camera: camera, printer: printer, upload: upload))
        window.center()
        window.setFrameAutosaveName("3DPrintMainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window

        printer.onConnected = { [weak camera] in camera?.printerDidConnect() }
        camera.start()
        printer.start()
        menuBar = MenuBarController(printer: printer) { [weak self] in self?.showMainWindow() }
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        camera.stop()
        upload.stop()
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
            item("About 3D Print", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide 3D Print", #selector(NSApplication.hide(_:)), key: "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option]),
            .separator(),
            item("Quit 3D Print", #selector(NSApplication.terminate(_:)), key: "q")
        ]))
        main.addItem(submenu(title: "Edit", items: [
            item("Undo", Selector(("undo:")), key: "z"),
            item("Redo", Selector(("redo:")), key: "z", modifiers: [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), key: "x"),
            item("Copy", #selector(NSText.copy(_:)), key: "c"),
            item("Paste", #selector(NSText.paste(_:)), key: "v"),
            item("Select All", #selector(NSText.selectAll(_:)), key: "a")
        ]))
        main.addItem(submenu(title: "Window", items: [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m"),
            item("Close", #selector(NSWindow.performClose(_:)), key: "w")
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
