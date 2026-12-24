import Foundation

enum KeychainPasswords {
    private static let environmentKey = "CAMERA_PASSWORD"
    private static let securityTool = "/usr/bin/security"

    static func read(service: String, account: String) async -> String? {
        if let override = ProcessInfo.processInfo.environment[environmentKey], !override.isEmpty { return override }
        let arguments = ["find-generic-password", "-s", service, "-a", account, "-w"]
        guard let output = try? await ProcessRunner.run(securityTool, arguments: arguments) else { return nil }
        let password = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines)
        return password.isEmpty ? nil : password
    }
}
