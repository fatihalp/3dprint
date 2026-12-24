import SwiftUI

struct ConnectionSheet: View {
    @ObservedObject var printer: PrinterViewModel
    @Environment(\.dismiss) private var dismiss

    private var isBusy: Bool { printer.link == .connecting || printer.isSearching }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SheetHeader(title: String(localized: "Printer connection"), subtitle: String(localized: "These values are on the printer's screen under Settings › Network › LAN Only Mode.")) {}

            Form {
                TextField("IP address", text: $printer.settings.ip, prompt: Text("192.168.1.50"))
                TextField("Serial number", text: $printer.settings.serialNumber)
                TextField("Access code", text: $printer.settings.accessCode).onSubmit { printer.connect() }
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)

            HStack(spacing: Spacing.xs) {
                if isBusy { ProgressView().controlSize(.small) }
                StatusPill(text: printer.linkMessage ?? printer.phase.title, tone: printer.isConnected ? .positive : .warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Spacing.sm) {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if printer.isConnected || isBusy {
                    Button(isBusy ? "Cancel" : "Disconnect") { printer.disconnect() }
                }
                Button(printer.isConnected ? "Reconnect" : "Connect") { printer.connect() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!printer.settings.isComplete || printer.link == .connecting)
            }
            .controlSize(.large)
        }
        .padding(Spacing.lg)
        .frame(width: 480)
    }
}

struct MCPConfigPopover: View {
    private var configuration: String {
        let path = Bundle.main.executablePath ?? "/Applications/3D Print.app/Contents/MacOS/3D Print"
        return """
        {
          "mcpServers": {
            "3dprint": {
              "command": "\(path)",
              "args": ["--mcp"]
            }
          }
        }
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Connect to AI").font(.headline)
            Text("Add this configuration to an app such as Claude to let it watch and control the printer.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            CodeBlock(text: configuration)
            CopyButton(title: "Copy configuration", text: configuration)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.md)
        .frame(width: 380)
    }
}
