import Foundation

public enum PowerSettingsParser {
    private enum Section {
        case none
        case battery
        case ac
    }

    public static func parse(_ output: String) -> PowerSettings {
        var settings = PowerSettings()
        var section: Section = .none

        for rawLine in output.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("Battery Power:") {
                section = .battery
                continue
            }
            if trimmed.hasPrefix("AC Power:") {
                section = .ac
                continue
            }

            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2 else { continue }
            let key = String(parts[0])
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)

            switch section {
            case .battery:
                settings.battery[key] = value
            case .ac:
                settings.ac[key] = value
            case .none:
                break
            }
        }

        return settings
    }
}
