import SwiftUI

struct ConnectionSheet: View {
    @ObservedObject var printer: PrinterViewModel
    @Environment(\.dismiss) private var dismiss

    private var isBusy: Bool { printer.link == .connecting || printer.isSearching }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SheetHeader(title: "Yazıcı bağlantısı", subtitle: "Bu değerler yazıcının ekranında, Ayarlar › Ağ › Yalnız LAN altındadır.") {}

            Form {
                TextField("IP adresi", text: $printer.settings.ip, prompt: Text("192.168.1.50"))
                TextField("Seri numarası", text: $printer.settings.serialNumber)
                TextField("Erişim kodu", text: $printer.settings.accessCode).onSubmit { printer.connect() }
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)

            HStack(spacing: Spacing.xs) {
                if isBusy { ProgressView().controlSize(.small) }
                StatusPill(text: printer.linkMessage ?? printer.phase.turkishLabel, tone: printer.isConnected ? .positive : .warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Spacing.sm) {
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if printer.isConnected || isBusy {
                    Button(isBusy ? "Vazgeç" : "Bağlantıyı kes") { printer.disconnect() }
                }
                Button(printer.isConnected ? "Yeniden bağlan" : "Bağlan") { printer.connect() }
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
            Text("Yapay zekaya bağla").font(.headline)
            Text("Bu ayarı Claude gibi bir uygulamaya ekleyin; yazıcıyı izleyip yönetebilir.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            CodeBlock(text: configuration)
            CopyButton(title: "Ayarı kopyala", text: configuration)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.md)
        .frame(width: 380)
    }
}
