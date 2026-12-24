import AppKit
import Combine
import SwiftUI

@MainActor
final class MenuBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let printer: PrinterViewModel
    private var subscriptions = Set<AnyCancellable>()

    init(printer: PrinterViewModel, onOpenMainWindow: @escaping () -> Void) {
        self.printer = printer
        super.init()

        let content = NSHostingController(rootView: MenuBarPopoverView(printer: printer) { [weak self] in
            self?.popover.performClose(nil)
            onOpenMainWindow()
        })
        content.sizingOptions = .preferredContentSize
        popover.behavior = .transient
        popover.contentViewController = content

        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover(_:))
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        refreshButton()

        printer.$status
            .combineLatest(printer.$link)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.refreshButton() }
            .store(in: &subscriptions)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func refreshButton() {
        guard let button = statusItem.button else { return }
        let phase = printer.phase
        let status = printer.status

        let symbol: String
        var title = ""
        switch phase {
        case .offline:
            symbol = "cube.transparent"
        case .paused:
            symbol = "pause.circle.fill"
            title = " Duraklatıldı" + (status.progress.map { " %\($0)" } ?? "")
        case .printing, .pausing:
            symbol = "cube.fill"
            let parts = [status.progress.map { "%\($0)" }, status.remainingSeconds.flatMap { $0 > 0 ? Format.turkishDuration($0) : nil }].compactMap { $0 }
            title = " " + (parts.isEmpty ? phase.turkishLabel : parts.joined(separator: " · "))
        case .connecting:
            symbol = "cube"
        default:
            symbol = "cube"
            title = " " + phase.turkishLabel
        }

        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "3D Print")
        button.image?.isTemplate = true
        button.title = title
        button.toolTip = "\(printer.displayName) · \(phase.turkishLabel)"
    }
}
