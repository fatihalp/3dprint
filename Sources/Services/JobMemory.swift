import Foundation

/// What the printer does not repeat after a restart of the app: why a job was interrupted and which file on this Mac it came from.
enum JobMemory {
    private static let alertsKey = "job.alerts"
    private static let filesKey = "job.files"
    private static let fileLimit = 20

    /// Saves the alerts of a job, or restores them when the same job has not printed on since.
    static func sync(_ status: inout PrinterStatus) {
        guard !status.jobID.isEmpty, let elapsed = status.elapsedSeconds else { return }
        let defaults = UserDefaults.standard
        let saved = defaults.dictionary(forKey: alertsKey)
        if !status.alerts.isEmpty {
            guard saved?["job"] as? String != status.jobID || saved?["codes"] as? [Int] != status.alerts || saved?["elapsed"] as? Int != elapsed else { return }
            defaults.set(["job": status.jobID, "codes": status.alerts, "elapsed": elapsed], forKey: alertsKey)
        } else if status.phase.isPaused, let saved, saved["job"] as? String == status.jobID,
                  let codes = saved["codes"] as? [Int], let before = saved["elapsed"] as? Int, !PrinterStatus.hasPrintedOn(from: before, to: elapsed) {
            status.restoreAlerts(codes)
        }
    }

    static func remember(_ file: URL, as name: String) {
        var files = (UserDefaults.standard.array(forKey: filesKey) as? [[String]] ?? []).filter { $0.first != name }
        files.append([name, file.path])
        UserDefaults.standard.set(Array(files.suffix(fileLimit)), forKey: filesKey)
    }

    static func file(named name: String) -> URL? {
        let files = UserDefaults.standard.array(forKey: filesKey) as? [[String]] ?? []
        guard let path = files.last(where: { $0.first == name })?.last, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}
