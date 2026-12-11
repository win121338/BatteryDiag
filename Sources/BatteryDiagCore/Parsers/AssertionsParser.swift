import Foundation

public enum AssertionsParser {
    private enum Section {
        case none
        case systemWide
        case processList
        case kernel
    }

    public static func parse(_ output: String) -> AssertionsSnapshot {
        var snapshot = AssertionsSnapshot()
        var section: Section = .none

        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            // Header timestamp line e.g. "2026-12-11 16:00:00 +0800"
            if snapshot.timestamp == nil, let date = PmsetDateParser.parseTimestampPrefix(trimmed) {
                snapshot.timestamp = date
                continue
            }

            if trimmed.hasPrefix("Assertion status system-wide:") {
                section = .systemWide
                continue
            }
            if trimmed.hasPrefix("Listed by owning process:") {
                section = .processList
                continue
            }
            if trimmed.hasPrefix("Kernel Assertions:") {
                section = .kernel
                continue
            }
            if trimmed.hasPrefix("Idle sleep preventers:") || trimmed.hasPrefix("No assertions.") || trimmed.hasPrefix("No kernel assertions.") {
                section = .none
                continue
            }

            switch section {
            case .systemWide:
                let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
                if parts.count == 2, let val = Int(parts[1]) {
                    snapshot.systemWideFlags[String(parts[0])] = val
                }

            case .processList:
                if trimmed.hasPrefix("pid ") {
                    if let item = parseProcessAssertionLine(trimmed) {
                        snapshot.processAssertions.append(item)
                    }
                } else if trimmed.hasPrefix("Details:") || trimmed.hasPrefix("Localized:") {
                    if !snapshot.processAssertions.isEmpty {
                        let lastIdx = snapshot.processAssertions.count - 1
                        let existing = snapshot.processAssertions[lastIdx].details
                        snapshot.processAssertions[lastIdx].details = existing == nil ? trimmed : "\(existing!) | \(trimmed)"
                    }
                }

            case .kernel:
                if trimmed.hasPrefix("id="), let kernelItem = parseKernelAssertionLine(trimmed) {
                    snapshot.kernelAssertions.append(kernelItem)
                }

            case .none:
                break
            }
        }

        // Sort blocking assertions first, then longest duration first
        snapshot.processAssertions.sort { lhs, rhs in
            if lhs.blocksSystemSleep != rhs.blocksSystemSleep {
                return lhs.blocksSystemSleep && !rhs.blocksSystemSleep
            }
            return lhs.durationSeconds > rhs.durationSeconds
        }

        return snapshot
    }

    // Example:
    // pid 512(NotificationCenter): [0x0000123400018a12] 06:32:14 PreventUserIdleSystemSleep named: "com.apple.notificationcenter.widget.update"
    private static func parseProcessAssertionLine(_ line: String) -> ActiveAssertion? {
        let pattern = #"^pid\s+(\d+)\(([^)]+)\):\s+\[[^\]]+\]\s+(\d{2,}:\d{2}:\d{2})\s+(\S+)\s+named:\s+\"(.*)\""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              match.numberOfRanges >= 6,
              let pidRange = Range(match.range(at: 1), in: line),
              let procRange = Range(match.range(at: 2), in: line),
              let durRange = Range(match.range(at: 3), in: line),
              let typeRange = Range(match.range(at: 4), in: line),
              let reasonRange = Range(match.range(at: 5), in: line),
              let pid = Int(line[pidRange]) else {
            return nil
        }

        let duration = PmsetDateParser.parseHHMMSS(String(line[durRange])) ?? 0
        return ActiveAssertion(
            pid: pid,
            processName: String(line[procRange]),
            assertionType: String(line[typeRange]),
            reason: String(line[reasonRange]),
            durationSeconds: duration
        )
    }

    // Example:
    // id=501  level=255 0x4=USB creat=2026/12/11 10:00 description=com.apple.usb.externaldevice owner=IOUSBHostDevice
    private static func parseKernelAssertionLine(_ line: String) -> KernelAssertion? {
        let id = extractToken(line, pattern: #"id=(\S+)"#) ?? "unknown"
        let type = extractToken(line, pattern: #"0x[0-9a-fA-F]+=([^\s]+)"#) ?? "Kernel"
        let owner = extractToken(line, pattern: #"owner=([^\s]+)"#) ?? "Unknown"
        let desc = extractToken(line, pattern: #"description=(.*?)(?:\s+owner=|$)"#) ?? line
        return KernelAssertion(assertionId: id, type: type, owner: owner, description: desc.trimmingCharacters(in: .whitespaces))
    }

    private static func extractToken(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let r = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[r])
    }
}
