import Foundation

public enum PmsetDateParser {
    /// Fast, thread-safe parser for macOS pmset timestamp prefixes: "YYYY-MM-DD HH:MM:SS +0800"
    public static func parseTimestampPrefix(_ line: String) -> Date? {
        let utf8 = Array(line.utf8)
        guard utf8.count >= 25 else { return nil }

        // Basic structural check: YYYY-MM-DD HH:MM:SS ±HHMM
        guard utf8[4] == 45, utf8[7] == 45, utf8[10] == 32,
              utf8[13] == 58, utf8[16] == 58, utf8[19] == 32 else {
            return nil
        }

        let signByte = utf8[20]
        guard signByte == 43 || signByte == 45 else { return nil } // '+' or '-'

        guard let year = parseInt(utf8, 0, 4),
              let month = parseInt(utf8, 5, 2),
              let day = parseInt(utf8, 8, 2),
              let hour = parseInt(utf8, 11, 2),
              let minute = parseInt(utf8, 14, 2),
              let second = parseInt(utf8, 17, 2),
              let tzHour = parseInt(utf8, 21, 2),
              let tzMin = parseInt(utf8, 23, 2) else {
            return nil
        }

        guard (1970...2100).contains(year),
              (1...12).contains(month),
              (1...31).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...60).contains(second) else {
            return nil
        }

        var tmValue = tm()
        tmValue.tm_year = Int32(year - 1900)
        tmValue.tm_mon = Int32(month - 1)
        tmValue.tm_mday = Int32(day)
        tmValue.tm_hour = Int32(hour)
        tmValue.tm_min = Int32(minute)
        tmValue.tm_sec = Int32(second)

        let utcEpoch = timegm(&tmValue)
        let tzSign = (signByte == 43) ? 1 : -1
        let tzOffsetSeconds = tzSign * (tzHour * 3600 + tzMin * 60)

        return Date(timeIntervalSince1970: TimeInterval(utcEpoch - tzOffsetSeconds))
    }

    /// Parses duration strings like "06:32:14" or "120:05:00" into seconds.
    public static func parseHHMMSS(_ text: String) -> TimeInterval? {
        let parts = text.split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]) else {
            return nil
        }
        return h * 3600 + m * 60 + s
    }

    private static func parseInt(_ bytes: [UInt8], _ start: Int, _ count: Int) -> Int? {
        var result = 0
        for i in start..<(start + count) {
            let b = bytes[i]
            guard b >= 48 && b <= 57 else { return nil }
            result = result * 10 + Int(b - 48)
        }
        return result
    }
}
