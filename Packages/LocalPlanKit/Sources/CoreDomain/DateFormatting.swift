import Foundation

public enum DateFormatting {
    private final class FormatterCache: @unchecked Sendable {
        let lock = NSLock()
        let fractionalISO: ISO8601DateFormatter
        let standardISO: ISO8601DateFormatter
        let dateOnly: DateFormatter

        init() {
            let frac = ISO8601DateFormatter()
            frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.fractionalISO = frac

            let std = ISO8601DateFormatter()
            std.formatOptions = [.withInternetDateTime]
            self.standardISO = std

            let date = DateFormatter()
            date.calendar = Calendar(identifier: .gregorian)
            date.locale = Locale(identifier: "en_US_POSIX")
            date.timeZone = TimeZone(secondsFromGMT: 0)
            date.dateFormat = "yyyy-MM-dd"
            self.dateOnly = date
        }
    }

    private static let cache = FormatterCache()

    public static func string(from date: Date) -> String {
        cache.lock.withLock {
            cache.fractionalISO.string(from: date)
        }
    }

    public static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        return cache.lock.withLock {
            if let date = cache.fractionalISO.date(from: trimmed) {
                return date
            }
            if let date = cache.standardISO.date(from: trimmed) {
                return date
            }
            if trimmed.count == 10, let date = cache.dateOnly.date(from: trimmed) {
                return date
            }
            return nil
        }
    }
}
