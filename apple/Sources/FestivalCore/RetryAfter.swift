import Foundation

/// Bounded parsing for HTTP `Retry-After` delta-seconds and HTTP-date values.
public enum RetryAfter {
    /// Parse an HTTP `Retry-After` delta-seconds or HTTP-date value without imposing an artificial upper cap.
    ///
    /// - Parameters:
    ///   - raw: Raw `Retry-After` header value.
    ///   - now: Reference time used when parsing HTTP-date headers.
    /// - Returns: Non-negative whole seconds to wait, or `nil` when absent or invalid.
    public static func parsedSeconds(_ raw: String?, now: Date = .now) -> Int? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if let delta = Int(raw) {
            return max(0, delta)
        }
        for formatter in Self.httpDateFormatters {
            if let date = formatter.date(from: raw) {
                return max(0, Int(ceil(date.timeIntervalSince(now))))
            }
        }
        return nil
    }

    /// Return a bounded retry delay, defaulting to one minute when absent or invalid.
    public static func seconds(_ raw: String?, now: Date = .now) -> Int {
        guard let parsed = Self.parsedSeconds(raw, now: now) else { return 60 }
        return min(300, max(1, parsed))
    }

    private static let httpDateFormatters: [DateFormatter] = [
        "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'",
        "EEEE',' dd-MMM-yy HH':'mm':'ss 'GMT'",
        "EEE MMM d HH':'mm':'ss yyyy"
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        return formatter
    }
}

