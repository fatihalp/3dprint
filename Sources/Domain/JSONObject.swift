import Foundation

typealias JSONObject = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String? { self[key] as? String }

    func nonEmptyString(_ key: String) -> String? {
        guard let value = string(key), !value.isEmpty else { return nil }
        return value
    }

    func int(_ key: String) -> Int? { self[key] as? Int }

    func double(_ key: String) -> Double? { self[key] as? Double }

    func bool(_ key: String) -> Bool? {
        if let flag = self[key] as? Bool { return flag }
        return int(key).map { $0 != 0 }
    }

    func object(_ key: String) -> JSONObject? { self[key] as? JSONObject }

    func objects(_ key: String) -> [JSONObject]? { self[key] as? [JSONObject] }

    func firstValue(forKeys keys: [String]) -> Any? {
        keys.lazy.compactMap { self[$0] }.first
    }
}

enum JSON {
    static func data(_ object: Any, pretty: Bool = false) -> Data? {
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return try? JSONSerialization.data(withJSONObject: object, options: options)
    }

    static func string(_ object: Any, pretty: Bool = false) -> String {
        data(object, pretty: pretty).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func object(from data: Data) -> JSONObject? {
        try? JSONSerialization.jsonObject(with: data) as? JSONObject
    }

    static func object(from text: String) -> JSONObject? {
        object(from: Data(text.utf8))
    }
}
