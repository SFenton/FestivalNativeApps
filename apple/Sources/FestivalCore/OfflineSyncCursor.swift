import Foundation

// MARK: - Offline cursor

/// Deterministic FFLS `s1.` flat cursor codec, never shared with artwork or Songs.
public enum OfflineSyncCursor {
    public static func encode(_ values: [String: String]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .withoutEscapingSlashes])
        return "s1." + data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func decode(_ value: String) throws -> [String: String] {
        guard value.hasPrefix("s1."), value.utf8.count <= 4096 else { throw FestivalAPIError.invalidResponse }
        var encoded = String(value.dropFirst(3)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while encoded.count % 4 != 0 { encoded += "=" }
        guard let data = Data(base64Encoded: encoded),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { throw FestivalAPIError.invalidResponse }
        return values
    }
    public static func validSubject(_ key: String) -> Bool {
        if key.hasPrefix("p:") {
            let value = key.dropFirst(2)
            return value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        if key.hasPrefix("b:") {
            let value = String(key.dropFirst(2)); return UUID(uuidString: value)?.uuidString.lowercased() == value
        }
        return false
    }
}
