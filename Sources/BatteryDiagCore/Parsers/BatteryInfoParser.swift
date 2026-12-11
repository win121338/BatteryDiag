import Foundation

public enum BatteryInfoParser {
    public static func parse(
        ioregOutput: String,
        pmsetBattOutput: String,
        spPowerDataOutput: String = "",
        ioregClamshellOutput: String = ""
    ) -> BatteryHardwareInfo {
        var info = BatteryHardwareInfo()

        // 1. Parse ioreg -rn AppleSmartBattery
        var cycleCount: Int?
        var designCapacity: Int?
        var appleRawMax: Int?
        var nominalChargeCapacity: Int?
        var maxCapacity: Int?
        var currentCapacity: Int?
        var appleRawCurrent: Int?
        var isCharging: Bool?
        var externalConnected: Bool?
        var fullyCharged: Bool?
        var voltage: Int?
        var amperage: Int?
        var instantAmperage: Int?
        var temperature: Int?
        var adapterWatts: Int?
        var timeRemaining: Int?
        var deviceName: String?

        let lines = ioregOutput.split(separator: "\n", omittingEmptySubsequences: false)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            // Handle inline dictionaries (e.g. "BatteryData" = {...,"DesignCapacity"=5103,...} and "AdapterDetails" = {...,"Watts"=67})
            if line.contains("\"AdapterDetails\"") && adapterWatts == nil {
                if let watts = extractInlineInt(from: line, key: "Watts") {
                    adapterWatts = watts
                }
            }
            if line.contains("\"BatteryData\"") {
                if designCapacity == nil {
                    designCapacity = extractInlineInt(from: line, key: "DesignCapacity")
                }
                if appleRawMax == nil {
                    appleRawMax = extractInlineInt(from: line, key: "AppleRawMaxCapacity")
                }
                if nominalChargeCapacity == nil {
                    nominalChargeCapacity = extractInlineInt(from: line, key: "NominalChargeCapacity")
                }
                if cycleCount == nil {
                    cycleCount = extractInlineInt(from: line, key: "CycleCount")
                }
            }

            guard let eqRange = line.range(of: " = ") else { continue }
            let lhs = line[..<eqRange.lowerBound]
                .replacingOccurrences(of: "|", with: "")
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let rhs = line[eqRange.upperBound...].trimmingCharacters(in: .whitespaces)

            switch lhs {
            case "CycleCount":
                cycleCount = Int(rhs)
            case "DesignCapacity":
                designCapacity = Int(rhs)
            case "AppleRawMaxCapacity":
                appleRawMax = Int(rhs)
            case "NominalChargeCapacity":
                nominalChargeCapacity = Int(rhs)
            case "MaxCapacity":
                maxCapacity = Int(rhs)
            case "CurrentCapacity":
                currentCapacity = Int(rhs)
            case "AppleRawCurrentCapacity":
                appleRawCurrent = Int(rhs)
            case "IsCharging":
                isCharging = parseBool(rhs)
            case "ExternalConnected":
                externalConnected = parseBool(rhs)
            case "FullyCharged":
                fullyCharged = parseBool(rhs)
            case "Voltage":
                voltage = Int(rhs)
            case "Amperage":
                amperage = parseSignedInt64(rhs)
            case "InstantAmperage":
                instantAmperage = parseSignedInt64(rhs)
            case "Temperature":
                temperature = Int(rhs)
            case "TimeRemaining":
                if let t = Int(rhs), t < 65535 {
                    timeRemaining = t
                }
            case "Watts":
                if adapterWatts == nil {
                    adapterWatts = Int(rhs)
                }
            case "DeviceName":
                deviceName = rhs.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            default:
                break
            }
        }

        info.cycleCount = cycleCount
        info.designCapacityMAh = designCapacity
        info.nominalCapacityMAh = nominalChargeCapacity
        info.deviceName = deviceName
        info.isExternalConnected = externalConnected
        info.voltageMV = voltage
        info.adapterWatts = adapterWatts
        info.timeRemainingMinutes = timeRemaining

        // Current physical lid state from AppleClamshellState (Yes = closed, No = open)
        if !ioregClamshellOutput.isEmpty {
            for rawLine in ioregClamshellOutput.split(separator: "\n") {
                if rawLine.contains("AppleClamshellState") {
                    if rawLine.contains("Yes") {
                        info.isClamshellClosedNow = true
                    } else if rawLine.contains("No") {
                        info.isClamshellClosedNow = false
                    }
                    break
                }
            }
        }

        // Prefer physical mAh capacities (Apple Silicon reports MaxCapacity=100 as percentage)
        let realMaxMAh = appleRawMax ?? nominalChargeCapacity ?? ((maxCapacity ?? 0) > 100 ? maxCapacity : nil)
        let realCurrentMAh = appleRawCurrent ?? ((currentCapacity ?? 0) > 100 ? currentCapacity : nil)
        info.maxCapacityMAh = realMaxMAh
        info.currentCapacityMAh = realCurrentMAh

        // Raw cell capacity ratio (can differ by 1-4% from official macOS Maximum Capacity due to Battery Health Management)
        if let maxCap = realMaxMAh, let design = designCapacity, design > 0 {
            let rawRatio = min(110.0, (Double(maxCap) / Double(design)) * 100.0)
            info.rawCapacityHealthPercent = (rawRatio * 10).rounded() / 10
        }

        // Current percentage from ioreg
        if let cur = currentCapacity, let maxC = maxCapacity, maxC == 100, cur <= 100 {
            info.currentPercent = cur
        } else if let cur = realCurrentMAh, let maxC = realMaxMAh, maxC > 0 {
            info.currentPercent = Int((Double(cur) / Double(maxC) * 100.0).rounded())
        }

        // Amperage & Watts
        let amp = instantAmperage ?? amperage
        info.amperageMA = amp
        if let v = voltage, let a = amp {
            let watts = (Double(v) / 1000.0) * (Double(a) / 1000.0)
            info.powerWatts = (watts * 100).rounded() / 100
        }

        // Temperature: AppleSmartBattery typically uses centi-Celsius (e.g., 3015 = 30.15°C) or centi-Kelvin (e.g., 30315 = 30.0°C)
        if let temp = temperature, temp > 0 {
            let celsius: Double
            if temp > 20000 {
                celsius = Double(temp) / 100.0 - 273.15
            } else if temp > 100 {
                celsius = Double(temp) / 100.0
            } else {
                celsius = Double(temp)
            }
            if celsius > -20 && celsius < 100 {
                info.temperatureCelsius = (celsius * 10).rounded() / 10
            }
        }

        // Power source & charging state from ioreg
        if let ext = externalConnected {
            info.powerSource = ext ? .ac : .battery
            if ext {
                if isCharging == true {
                    info.chargingState = .charging
                } else if fullyCharged == true {
                    info.chargingState = .charged
                } else {
                    info.chargingState = .acNotCharging
                }
            } else {
                info.chargingState = .discharging
            }
        }

        // 2. Supplement / fallback from `pmset -g batt` and `system_profiler SPPowerDataType`
        parsePmsetBatt(pmsetBattOutput, into: &info)
        parseSystemProfiler(spPowerDataOutput, into: &info)

        // Primary health percent: ALWAYS prefer official macOS System Report value to match System Settings!
        info.healthPercent = info.systemHealthPercent ?? info.rawCapacityHealthPercent

        // 3. Classify hardware health
        if info.healthStatus == .unknown {
            if let health = info.healthPercent {
                if health >= 80 {
                    info.healthStatus = (info.cycleCount ?? 0) >= 900 ? .aging : .healthy
                } else if health >= 70 {
                    info.healthStatus = .aging
                } else {
                    info.healthStatus = .serviceRecommended
                }
            }
        }

        return info
    }

    private static func parseSystemProfiler(_ output: String, into info: inout BatteryHardwareInfo) {
        guard !output.isEmpty else { return }
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()

            // Maximum Capacity: 100% / 最大容量: 100%
            if lower.contains("maximum capacity:") || line.contains("最大容量:") || line.contains("最大容量：") {
                if let pctStr = firstMatch(in: line, pattern: #"(\d{1,3}(?:\.\d+)?)\s*%"#),
                   let pct = Double(pctStr) {
                    info.systemHealthPercent = pct
                }
            }

            // Cycle Count: 57 / 循环计数: 57
            if info.cycleCount == nil && (lower.contains("cycle count:") || line.contains("循环计数:") || line.contains("循环计数：")) {
                if let valStr = firstMatch(in: line, pattern: #"(\d+)"#), let val = Int(valStr) {
                    info.cycleCount = val
                }
            }

            // Condition: Normal / 状态: 正常
            if lower.contains("condition:") || line.contains("状态:") || line.contains("状态：") {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2 {
                    info.conditionText = parts[1].trimmingCharacters(in: .whitespaces)
                }
                if lower.contains("normal") || line.contains("正常") {
                    info.healthStatus = .healthy
                } else if lower.contains("service") || lower.contains("replace") || line.contains("维修") || line.contains("更换") {
                    info.healthStatus = .serviceRecommended
                }
            }

            // Wattage (W): 67
            if info.adapterWatts == nil && (lower.contains("wattage") || line.contains("瓦数")) {
                if let valStr = firstMatch(in: line, pattern: #"(\d+)"#), let w = Int(valStr), w > 0 {
                    info.adapterWatts = w
                }
            }
        }
    }

    private static func parsePmsetBatt(_ output: String, into info: inout BatteryHardwareInfo) {
        for rawLine in output.split(separator: "\n") {
            let line = String(rawLine)
            if line.contains("'AC Power'") {
                info.powerSource = .ac
            } else if line.contains("'Battery Power'") {
                info.powerSource = .battery
            }

            if line.contains("InternalBattery") {
                if let match = firstMatch(in: line, pattern: #"(\d{1,3})%"#),
                   let pct = Int(match) {
                    info.currentPercent = pct
                }

                let lower = line.lowercased()
                if lower.contains("discharging") {
                    info.chargingState = .discharging
                } else if lower.contains("not charging") || lower.contains("finishing charge") {
                    info.chargingState = .acNotCharging
                } else if lower.contains("charging") {
                    info.chargingState = .charging
                } else if lower.contains("charged") {
                    info.chargingState = .charged
                }

                if info.timeRemainingMinutes == nil,
                   let hhmm = firstMatchGroups(in: line, pattern: #"(\d+):(\d{2})\s+remaining"#),
                   hhmm.count == 2,
                   let h = Int(hhmm[0]),
                   let m = Int(hhmm[1]) {
                    info.timeRemainingMinutes = h * 60 + m
                }
            }
        }
    }

    private static func parseBool(_ raw: String) -> Bool? {
        switch raw.lowercased() {
        case "yes", "true", "1": return true
        case "no", "false", "0": return false
        default: return nil
        }
    }

    private static func parseSignedInt64(_ raw: String) -> Int? {
        if let signed = Int64(raw) {
            return Int(signed)
        }
        if let unsigned = UInt64(raw) {
            let signed = Int64(bitPattern: unsigned)
            return Int(clamping: signed)
        }
        return nil
    }

    private static func extractInlineInt(from line: String, key: String) -> Int? {
        let pattern = "\"\(key)\"\\s*=\\s*(\\d+)"
        guard let str = firstMatch(in: line, pattern: pattern) else { return nil }
        return Int(str)
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        firstMatchGroups(in: text, pattern: pattern)?.first
    }

    private static func firstMatchGroups(in text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1 else {
            return nil
        }
        var results: [String] = []
        for idx in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: idx), in: text) {
                results.append(String(text[r]))
            }
        }
        return results
    }
}
