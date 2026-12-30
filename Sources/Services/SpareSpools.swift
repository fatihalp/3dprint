import Foundation

enum SpareSpools {
    struct Relabel: Codable, Equatable {
        let slot: Int
        let original: FilamentProfile
        let label: FilamentProfile
        let date: Date
    }

    private static let ignoresColorKey = "spares.ignoresColor"
    private static let relabelsKey = "spares.relabels"
    private static let startupTime: TimeInterval = 120

    static var ignoresColor: Bool {
        get { UserDefaults.standard.object(forKey: ignoresColorKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: ignoresColorKey) }
    }

    static func slots(for slot: Int, in status: PrinterStatus) -> [FilamentSlot] {
        guard ignoresColor, status.autoRefill == true, let main = status.slot(slot), !main.isEmpty, !main.filamentType.isEmpty else { return [] }
        return status.slots.filter {
            $0.id != slot && !$0.isEmpty && $0.filamentType.caseInsensitiveCompare(main.filamentType) == .orderedSame
        }
    }

    static func relabels(for slot: Int, in status: PrinterStatus, now: Date = Date()) -> [Relabel] {
        guard let label = status.slot(slot)?.editableProfile else { return [] }
        let known = saved
        return slots(for: slot, in: status).filter { $0.editableProfile != label }.map { spare in
            let current = spare.editableProfile
            let original = known.first { $0.slot == spare.id && $0.label == current }?.original ?? current
            return Relabel(slot: spare.id, original: original, label: label, date: now)
        }
    }

    static func remember(_ relabel: Relabel) {
        saved = saved.filter { $0.slot != relabel.slot } + [relabel]
    }

    static func forget(_ relabel: Relabel) {
        saved = saved.filter { $0 != relabel }
    }

    static func finished(in status: PrinterStatus, now: Date = Date()) -> [Relabel] {
        guard status.hasSnapshot, !status.hasActiveJob, status.phase == .idle || status.phase == .completed, !status.slots.isEmpty else { return [] }
        return saved.filter { now.timeIntervalSince($0.date) > startupTime }
    }

    static func isUnchanged(_ relabel: Relabel, in status: PrinterStatus) -> Bool {
        guard let slot = status.slot(relabel.slot), !slot.isEmpty else { return false }
        return slot.editableProfile == relabel.label
    }

    private static var saved: [Relabel] {
        get {
            UserDefaults.standard.data(forKey: relabelsKey).flatMap { try? JSONDecoder().decode([Relabel].self, from: $0) } ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: relabelsKey) }
    }
}
