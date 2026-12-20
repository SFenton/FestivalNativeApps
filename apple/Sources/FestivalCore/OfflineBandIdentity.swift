import CryptoKit
import Foundation

// MARK: - Band identity

/// Canonical deterministic band identity matching FFLS `BandIdentity.CreateBandId`, shared with WS-8.
public enum OfflineBandIdentity {
    /// Reproduce C# `new Guid(byte[]).ToString("D")` with the version-5 SHA-256 UUID layout.
    ///
    /// - Parameters:
    ///   - bandType: Wire band type string (for example `"Band_Duets"`).
    ///   - teamKey: Colon-delimited member team key.
    /// - Returns: Lowercase hyphenated RFC 4122 UUID string.
    public static func createBandId(bandType: String, teamKey: String) -> String {
        let text = "\(bandType.trimmingCharacters(in: .whitespacesAndNewlines)):\(teamKey.trimmingCharacters(in: .whitespacesAndNewlines))"
        var bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        bytes[7] = (bytes[7] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        bytes.swapAt(0, 3); bytes.swapAt(1, 2); bytes.swapAt(4, 5); bytes.swapAt(6, 7)
        let hex = Array(bytes.map { String(format: "%02x", $0) }.joined())
        return String(hex[0..<8]) + "-" + String(hex[8..<12]) + "-" +
            String(hex[12..<16]) + "-" + String(hex[16..<20]) + "-" + String(hex[20..<32])
    }
}
