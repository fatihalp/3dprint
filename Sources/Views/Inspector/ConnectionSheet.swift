import SwiftUI

struct ConnectionSheet: View {
    @ObservedObject var printer: PrinterViewModel
    @Environment(\.dismiss) private var dismiss

    private var isBusy: Bool { printer.link == .connecting }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SheetHeader(
                systemImage: printer.isConnected ? "wifi" : "wifi.slash",
                title: "Printer LAN connection",
                subtitle: "Elegoo Centauri Carbon 2 · local MQTT (port 1883)",
                tone: printer.isConnected ? .positive : .warning
            ) {
                StatusPill(text: printer.isConnected ? "Connected" : "Offline", tone: printer.isConnected ? .positive : .critical)
            }

            Banner(
                tone: .info,
                systemImage: "info.circle.fill",
                title: "Where to find these values",
                message: "On the printer's touchscreen open Settings → Network → LAN Only Mode to see the IP address, serial number and access code."
            )

            VStack(alignment: .leading, spacing: Spacing.md) {
                LabeledField("Printer IP address") {
                    TextField("192.168.1.50", text: $printer.settings.ip)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }
                LabeledField("Serial number") {
                    TextField("Printer serial number", text: $printer.settings.serialNumber)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }
                LabeledField("LAN access code") {
                    TextField("Access code from the printer screen", text: $printer.settings.accessCode)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit { printer.connect() }
                }
            }
            .controlSize(.large)

            if let message = printer.linkMessage, !message.isEmpty {
                HStack(spacing: Spacing.xs) {
                    if isBusy || printer.isSearching {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: printer.isConnected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    }
                    Text(message).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(printer.isConnected ? Color.green : Color.orange)
                .accessibilityElement(children: .combine)
            }

            Divider()

            HStack(spacing: Spacing.sm) {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if printer.isConnected || isBusy || printer.isSearching {
                    Button(isBusy || printer.isSearching ? "Cancel" : "Disconnect", role: .destructive) { printer.disconnect() }
                }
                Spacer()
                Button { printer.connect() } label: {
                    Label(printer.isConnected ? "Reconnect" : "Connect", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!printer.settings.isComplete || isBusy)
            }
            .controlSize(.large)
        }
        .padding(Spacing.lg)
        .frame(width: 520)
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
            HStack {
                Text("MCP server").font(.headline)
                Spacer()
                StatusPill(text: "stdio", tone: .info)
            }
            Text("Add this to Claude Desktop, Cursor or any MCP-compatible client to monitor prints, capture camera snapshots and print .gcode files.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(configuration)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.sm))
            HStack {
                Spacer()
                CopyButton(title: "Copy config", text: configuration)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(Spacing.md)
        .frame(width: 360)
    }
}
