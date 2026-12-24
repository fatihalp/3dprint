import Foundation

struct PrinterSettings: Equatable {
    var ip = ""
    var serialNumber = ""
    var accessCode = ""

    var trimmed: PrinterSettings {
        PrinterSettings(
            ip: ip.trimmingCharacters(in: .whitespacesAndNewlines),
            serialNumber: serialNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            accessCode: accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    var isComplete: Bool {
        let settings = trimmed
        return !settings.ip.isEmpty && !settings.serialNumber.isEmpty && !settings.accessCode.isEmpty
    }

    var missingFieldsMessage: String? {
        isComplete ? nil : "IP adresini, seri numarasını ve erişim kodunu girin."
    }
}

enum PrinterSettingsStore {
    private enum Key {
        static let ip = "cc2.printerIP"
        static let serialNumber = "cc2.printerSN"
        static let accessCode = "cc2.accessCode"
    }

    private enum EnvironmentKey {
        static let ip = "PRINTER_IP"
        static let serialNumber = "PRINTER_SN"
        static let accessCode = "PRINTER_ACCESS_CODE"
    }

    static var hasEnvironmentOverrides: Bool {
        let environment = ProcessInfo.processInfo.environment
        return [EnvironmentKey.ip, EnvironmentKey.serialNumber, EnvironmentKey.accessCode].contains { environment[$0] != nil }
    }

    static func load(environment: [String: String] = [:]) -> PrinterSettings {
        let defaults = UserDefaults.standard
        return PrinterSettings(
            ip: environment[EnvironmentKey.ip] ?? defaults.string(forKey: Key.ip) ?? "",
            serialNumber: environment[EnvironmentKey.serialNumber] ?? defaults.string(forKey: Key.serialNumber) ?? "",
            accessCode: environment[EnvironmentKey.accessCode] ?? defaults.string(forKey: Key.accessCode) ?? ""
        )
    }

    static func save(_ settings: PrinterSettings) {
        let defaults = UserDefaults.standard
        defaults.set(settings.ip, forKey: Key.ip)
        defaults.set(settings.serialNumber, forKey: Key.serialNumber)
        defaults.set(settings.accessCode, forKey: Key.accessCode)
    }

    /// Stores a rediscovered address without touching credentials, which may come from the environment.
    static func updateIP(_ ip: String, forSerialNumber serialNumber: String) {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Key.serialNumber) == serialNumber else { return }
        defaults.set(ip, forKey: Key.ip)
    }
}
