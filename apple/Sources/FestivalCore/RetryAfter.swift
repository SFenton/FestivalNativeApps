import Foundation

/// Bounded parsing for HTTP `Retry-After` delta-seconds and HTTP-date values.
public enum RetryAfter {
    /// Return a bounded retry delay, defaulting to one minute when absent or invalid.
    public static func seconds(_ raw: String?, now: Date = .now) -> Int {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return 60
        }
        if let delta = Int(raw) {
            return min(300, max(1, delta))
        }
        guard let date = Self.httpDateFormatter.date(from: raw) else { return 60 }
        return min(300, max(1, Int(ceil(date.timeIntervalSince(now)))))
    }

    private static let httpDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'"
        return formatter
    }()
}

