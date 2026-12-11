import Foundation

public enum PmsetLogParser {
    private static let chargeRegex = try! NSRegularExpression(pattern: #"Charge:\s*(\d{1,3})%?"#)
    private static let secsRegex = try! NSRegularExpression(pattern: #"(\d+)\s+secs\b"#)
    private static let assertionRegex = try! NSRegularExpression(
        pattern: #"PID\s+(\d+)\(([^)]+)\)\s+(Created|Released|TimedOut|ClientDied)\s+(\S+)\s+\"([^\"]*)\"\s+(\d{2,}:\d{2}:\d{2})(?:.*?\bid:(0x[0-9a-fA-F]+))?"#
    )
    private static let systemFlagsRegex = try! NSRegularExpression(pattern: #"\[System:\s*([^\]]+)\]"#)
    private static let dueToQuotedRegex = try! NSRegularExpression(pattern: #"due to\s+'([^']+)'"#)
    private static let dueToColonRegex = try! NSRegularExpression(pattern: #"due to\s+(.+?)(?:/\s*Using|\s+Using|\s+\(Charge:|$)"#)

    public static func parse(_ logOutput: String, since cutoffDate: Date? = nil) -> [PowerLogEvent] {
        var events: [PowerLogEvent] = []
        events.reserveCapacity(512)

        logOutput.enumerateLines { line, _ in
            guard line.count > 27 else { return }
            guard let timestamp = PmsetDateParser.parseTimestampPrefix(line) else { return }
            if let cutoff = cutoffDate, timestamp < cutoff {
                return
            }

            let remainder = String(line.dropFirst(26)).trimmingCharacters(in: .whitespaces)
            guard !remainder.isEmpty else { return }

            let domainSplit = remainder.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard domainSplit.count == 2 else { return }
            let domain = String(domainSplit[0])
            let message = String(domainSplit[1]).trimmingCharacters(in: .whitespaces)

            switch domain {
            case "Sleep":
                // Ignore multi-word informational domains like "Sleep Services"
                guard message.contains("Entering Sleep") || message.contains("Entering DarkWake") else { return }
                let powerSource = parsePowerSource(message)
                let charge = parseCharge(message)
                let duration = parseDurationSecs(message)
                let reason = parseSleepOrWakeReason(message)
                let isDarkWakeEntry = message.contains("Entering DarkWake")
                events.append(PowerLogEvent(
                    timestamp: timestamp,
                    kind: isDarkWakeEntry ? .darkWake : .sleep,
                    powerSource: powerSource,
                    chargePercent: charge,
                    durationSeconds: duration,
                    reason: reason,
                    rawLine: line
                ))

            case "Wake":
                // CRITICAL: Exclude multi-word domains "Wake Requests", "Wake Details", "Wake Time", etc.
                if message.hasPrefix("Requests") || message.hasPrefix("Details") || message.hasPrefix("Time") {
                    return
                }
                guard message.contains("Wake from") || message.contains("DarkWake to FullWake") || message.contains("FullWake") else {
                    return
                }
                let powerSource = parsePowerSource(message)
                let charge = parseCharge(message)
                let reason = parseSleepOrWakeReason(message)
                events.append(PowerLogEvent(
                    timestamp: timestamp,
                    kind: .wake,
                    powerSource: powerSource,
                    chargePercent: charge,
                    reason: reason,
                    rawLine: line
                ))

            case "DarkWake":
                guard message.contains("DarkWake from") || message.contains("Entering DarkWake") else { return }
                let powerSource = parsePowerSource(message)
                let charge = parseCharge(message)
                let duration = parseDurationSecs(message)
                let reason = parseSleepOrWakeReason(message)
                events.append(PowerLogEvent(
                    timestamp: timestamp,
                    kind: .darkWake,
                    powerSource: powerSource,
                    chargePercent: charge,
                    durationSeconds: duration,
                    reason: reason,
                    rawLine: line
                ))

            case "Assertions":
                if message.hasPrefix("Summary-") {
                    let powerSource = parsePowerSource(message)
                    let charge = parseCharge(message)
                    let flags = parseSystemFlags(message)
                    events.append(PowerLogEvent(
                        timestamp: timestamp,
                        kind: .summary,
                        powerSource: powerSource,
                        chargePercent: charge,
                        systemFlags: flags,
                        rawLine: line
                    ))
                } else if message.contains("PID ") {
                    if let ev = parseAssertionEvent(timestamp: timestamp, message: message, rawLine: line) {
                        events.append(ev)
                    }
                }

            case "Start":
                events.append(PowerLogEvent(
                    timestamp: timestamp,
                    kind: .systemStart,
                    reason: message,
                    rawLine: line
                ))

            case "Shutdown":
                events.append(PowerLogEvent(
                    timestamp: timestamp,
                    kind: .shutdown,
                    reason: message,
                    rawLine: line
                ))

            default:
                break
            }
        }

        events.sort { $0.timestamp < $1.timestamp }
        return events
    }

    private static func parseAssertionEvent(timestamp: Date, message: String, rawLine: String) -> PowerLogEvent? {
        let range = NSRange(message.startIndex..., in: message)
        guard let match = assertionRegex.firstMatch(in: message, range: range),
              match.numberOfRanges >= 7,
              let pidR = Range(match.range(at: 1), in: message),
              let procR = Range(match.range(at: 2), in: message),
              let actionR = Range(match.range(at: 3), in: message),
              let typeR = Range(match.range(at: 4), in: message),
              let reasonR = Range(match.range(at: 5), in: message),
              let durR = Range(match.range(at: 6), in: message),
              let pid = Int(message[pidR]) else {
            return nil
        }

        let action = String(message[actionR])
        let kind: PowerEventKind
        switch action {
        case "Created": kind = .assertionCreated
        case "Released": kind = .assertionReleased
        case "TimedOut": kind = .assertionTimedOut
        case "ClientDied": kind = .assertionClientDied
        default: return nil
        }

        var assertionId: String?
        if match.numberOfRanges > 7, let idR = Range(match.range(at: 7), in: message) {
            assertionId = String(message[idR])
        }

        let duration = PmsetDateParser.parseHHMMSS(String(message[durR]))
        let flags = parseSystemFlags(message)

        return PowerLogEvent(
            timestamp: timestamp,
            kind: kind,
            durationSeconds: duration,
            reason: String(message[reasonR]),
            pid: pid,
            processName: String(message[procR]),
            assertionType: String(message[typeR]),
            assertionId: assertionId,
            systemFlags: flags,
            rawLine: rawLine
        )
    }

    private static func parsePowerSource(_ message: String) -> PowerSource {
        let upper = message.uppercased()
        if upper.contains("USING BATT") || upper.contains("BATT(") {
            return .battery
        }
        if upper.contains("USING AC") || upper.contains("AC(") {
            return .ac
        }
        return .unknown
    }

    private static func parseCharge(_ message: String) -> Int? {
        let range = NSRange(message.startIndex..., in: message)
        guard let match = chargeRegex.firstMatch(in: message, range: range),
              match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: message) else {
            return nil
        }
        return Int(message[r])
    }

    private static func parseDurationSecs(_ message: String) -> TimeInterval? {
        let range = NSRange(message.startIndex..., in: message)
        guard let match = secsRegex.firstMatch(in: message, range: range),
              match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: message),
              let secs = Double(message[r]) else {
            return nil
        }
        return secs
    }

    private static func parseSystemFlags(_ message: String) -> [String] {
        let range = NSRange(message.startIndex..., in: message)
        guard let match = systemFlagsRegex.firstMatch(in: message, range: range),
              match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: message) else {
            return []
        }
        return message[r]
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    private static func parseSleepOrWakeReason(_ message: String) -> String? {
        let range = NSRange(message.startIndex..., in: message)
        if let match = dueToQuotedRegex.firstMatch(in: message, range: range),
           match.numberOfRanges > 1,
           let r = Range(match.range(at: 1), in: message) {
            return String(message[r]).trimmingCharacters(in: .whitespaces)
        }
        if let match = dueToColonRegex.firstMatch(in: message, range: range),
           match.numberOfRanges > 1,
           let r = Range(match.range(at: 1), in: message) {
            let cleaned = String(message[r])
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "/:")))
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }
}
