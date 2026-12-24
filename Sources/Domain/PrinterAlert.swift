import Foundation

enum PrinterAlert {
    private static let descriptions: [Int: LocalizedStringResource] = [
        101: "Bed did not heat up",
        102: "Bed temperature sensor is not connected",
        103: "Nozzle did not heat up",
        104: "Nozzle temperature sensor is not connected",
        105: "Nozzle temperature sensor is short-circuited",
        106: "Bed temperature sensor is short-circuited",
        107: "Print head overheated",
        108: "Bed overheated",
        109: "Air filter is near the end of its life",
        302: "X axis motor error",
        303: "Y axis motor error",
        304: "Z axis could not be homed",
        701: "Mainboard fan error",
        702: "Nozzle cooling fan error",
        703: "Part fan error",
        704: "Mainboard cannot communicate with the print head",
        706: "Case fan error",
        707: "Front cover of the print head is off",
        708: "Cutter lever did not return",
        709: "Filament could not be cut",
        901: "Chamber is too hot",
        902: "Chamber overheated",
        907: "Chamber is too hot, print paused",
        1202: "CANVAS ran out of filament",
        1203: "Filament does not arrive from CANVAS, the spool may be tangled",
        1204: "Filament does not arrive from CANVAS, the PTFE tube may be detached",
        1205: "Filament does not leave the head, it may be clogged",
        1206: "Filament does not leave the head, the spool may be tangled",
        1207: "Filament does not leave the head, the spool may be tangled or the head clogged",
        1208: "Filament could not be pulled out of the head, it may be clogged",
        1209: "Filament could not be pulled out of the head, CANVAS may be jammed",
        1210: "CANVAS does not respond",
        1211: "CANVAS ran out of filament",
        1212: "CANVAS could not prepare the filament",
        1220: "Extruder error",
        1231: "Filament could not be cut",
        1232: "Cutter lever did not return",
        1241: "Filament does not arrive from CANVAS, the spool may be tangled",
        1242: "Filament could not be pulled out of the head, CANVAS may be jammed",
        1243: "Filament does not leave the head, it may be clogged",
        1251: "Filament could not be pulled out of the head, CANVAS may be jammed",
        1252: "Filament could not be pulled out of the head, it may be clogged",
        1261: "Front cover of the print head is off",
        1262: "Cutter lever did not return",
        1263: "Filament does not leave the head, the spool may be tangled",
        1264: "Filament does not leave the head, the spool may be tangled or the head clogged",
        1265: "Filament sensor in the head does not work",
        1266: "Filament detection in the head is faulty",
        1267: "No filament detected in the head",
        1300: "Print file cannot be used",
        1301: "Print may have come loose (spaghetti)",
        1302: "Foreign object on the bed"
    ]

    private static let notices: Set<Int> = [109]

    static func isBlocking(_ code: Int) -> Bool { !notices.contains(code) }

    static func describe(_ code: Int) -> String {
        String(localized: descriptions[code] ?? "Unknown alert")
    }
}
