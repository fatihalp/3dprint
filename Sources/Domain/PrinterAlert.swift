import Foundation

/// Exception codes of the Centauri Carbon 2, as listed in ElegooSlicer's device page.
enum PrinterAlert {
    private static let descriptions: [Int: String] = [
        101: "Tabla ısınmadı",
        102: "Tabla sıcaklık sensörü bağlı değil",
        103: "Nozul ısınmadı",
        104: "Nozul sıcaklık sensörü bağlı değil",
        105: "Nozul sıcaklık sensörü kısa devre",
        106: "Tabla sıcaklık sensörü kısa devre",
        107: "Yazıcı kafası aşırı ısındı",
        108: "Tabla aşırı ısındı",
        109: "Hava filtresinin ömrü bitiyor",
        302: "X ekseni motor hatası",
        303: "Y ekseni motor hatası",
        304: "Z ekseni sıfırlanamadı",
        701: "Anakart fanı hatası",
        702: "Nozul soğutma fanı hatası",
        703: "Parça fanı hatası",
        704: "Anakart yazıcı kafasıyla haberleşemiyor",
        706: "Kasa fanı hatası",
        707: "Yazıcı kafasının ön kapağı çıkmış",
        708: "Kesici kolu geri dönmedi",
        709: "Filament kesilemedi",
        901: "Kabin çok sıcak",
        902: "Kabin aşırı ısındı",
        907: "Kabin çok sıcak, baskı duraklatıldı",
        1202: "CANVAS'ta filament bitti",
        1203: "Filament CANVAS'tan gelmiyor, makara dolanmış olabilir",
        1204: "Filament CANVAS'tan gelmiyor, PTFE boru takılı olmayabilir",
        1205: "Filament kafadan çıkmıyor, kafa tıkalı olabilir",
        1206: "Filament kafadan çıkmıyor, makara dolanmış olabilir",
        1207: "Filament kafadan çıkmıyor, makara dolanmış veya kafa tıkalı olabilir",
        1208: "Filament kafadan geri çekilemedi, kafa tıkalı olabilir",
        1209: "Filament kafadan geri çekilemedi, CANVAS sıkışmış olabilir",
        1210: "CANVAS ile haberleşilemiyor",
        1211: "CANVAS'ta filament bitti",
        1212: "CANVAS filamenti hazırlayamadı",
        1220: "Ekstruder hatası",
        1231: "Filament kesilemedi",
        1232: "Kesici kolu geri dönmedi",
        1241: "Filament CANVAS'tan gelmiyor, makara dolanmış olabilir",
        1242: "Filament kafadan geri çekilemedi, CANVAS sıkışmış olabilir",
        1243: "Filament kafadan çıkmıyor, kafa tıkalı olabilir",
        1251: "Filament kafadan geri çekilemedi, CANVAS sıkışmış olabilir",
        1252: "Filament kafadan geri çekilemedi, kafa tıkalı olabilir",
        1261: "Yazıcı kafasının ön kapağı çıkmış",
        1262: "Kesici kolu geri dönmedi",
        1263: "Filament kafadan çıkmıyor, makara dolanmış olabilir",
        1264: "Filament kafadan çıkmıyor, makara dolanmış veya kafa tıkalı olabilir",
        1265: "Kafadaki filament sensörü çalışmıyor",
        1266: "Kafadaki filament algılaması hatalı",
        1267: "Kafada filament algılanmadı",
        1300: "Baskı dosyası kullanılamıyor",
        1301: "Baskı dağılmış olabilir (spagetti)",
        1302: "Tablada yabancı cisim var"
    ]

    private static let notices: Set<Int> = [109]

    static func isBlocking(_ code: Int) -> Bool { !notices.contains(code) }

    static func describe(_ code: Int) -> String {
        descriptions[code] ?? "Bilinmeyen uyarı"
    }
}

extension SpeedMode {
    /// Elegoo's own control page uses these values for the first Centauri Carbon. It gives none for the Centauri Carbon 2.
    var factor: Double {
        switch self {
        case .silent: return 0.5
        case .balanced: return 1
        case .sport: return 1.3
        case .ludicrous: return 1.6
        }
    }

    static let explanation = """
    Dengeli hıza göre: Sessiz 0,5x · Dengeli 1x · Hızlı 1,3x · En hızlı 1,6x.
    Tahminidir: Elegoo bu oranları önceki Centauri Carbon için kullanıyor, Centauri Carbon 2 için yayımlamadı.
    """

    var turkishLabel: String {
        switch self {
        case .silent: return "Sessiz"
        case .balanced: return "Dengeli"
        case .sport: return "Hızlı"
        case .ludicrous: return "En hızlı"
        }
    }
}

extension PrinterStatus {
    var turkishSpeedLabel: String? { speedModeCode.map { SpeedMode(rawValue: $0)?.turkishLabel ?? "Mod \($0)" } }
}

extension PrinterPhase {
    var turkishLabel: String {
        switch self {
        case .offline: return "Bağlı değil"
        case .connecting: return "Bağlanıyor…"
        case .unknown: return "Durum bilinmiyor"
        case .idle: return "Hazır"
        case .printing: return "Basıyor"
        case .pausing: return "Duraklatılıyor"
        case .paused: return "Duraklatıldı"
        case .completed: return "Tamamlandı"
        case .busy(let name): return Self.busyLabels[name] ?? name
        }
    }

    private static let busyLabels = [
        "Initializing": "Açılıyor",
        "Loading Filament": "Filament yükleniyor",
        "Unloading Filament": "Filament çıkarılıyor",
        "Auto Leveling": "Tabla ölçülüyor",
        "PID Calibrating": "Isıtıcı ayarlanıyor",
        "Resonance Testing": "Titreşim ölçülüyor",
        "Self Checking": "Kendini denetliyor",
        "Updating": "Güncelleniyor",
        "Homing": "Sıfır noktasına gidiyor",
        "File Transferring": "Dosya alıyor",
        "Creating Timelapse": "Video hazırlıyor",
        "Extruder Operating": "Ekstruder çalışıyor",
        "Emergency Stop": "Acil durduruldu",
        "Power Loss Recovery": "Elektrik kesintisinden dönüyor"
    ]
}
