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
        let title = title(for: phase, status: printer.status)
        button.image = NSImage(systemSymbolName: symbol(for: phase), accessibilityDescription: "3D Print")
        button.image?.isTemplate = true
        button.title = title.isEmpty ? "" : " " + title
        button.toolTip = "\(printer.displayName) · \(phase.title)"
    }

    private func symbol(for phase: PrinterPhase) -> String {
        switch phase {
        case .offline: return "cube.transparent"
        case .paused: return "pause.circle.fill"
        case .printing, .pausing: return "cube.fill"
        default: return "cube"
        }
    }

    private func title(for phase: PrinterPhase, status: PrinterStatus) -> String {
        let progress = status.progress.map(Format.percent)
        switch phase {
        case .offline, .connecting:
            return ""
        case .paused:
            return [phase.title, progress].compactMap { $0 }.joined(separator: " ")
        case .printing, .pausing:
            let remaining = status.remainingSeconds.flatMap { $0 > 0 ? Format.duration($0) : nil }
            let parts = [progress, remaining].compactMap { $0 }
            return parts.isEmpty ? phase.title : parts.joined(separator: " · ")
        default:
            return phase.title
        }
    }
}
