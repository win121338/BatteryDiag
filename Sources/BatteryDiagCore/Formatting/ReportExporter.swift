import Foundation

public enum DurationFormatter {
    public static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return m > 0 ? "\(h)小时\(m)分" : "\(h)小时"
        } else if m > 0 {
            return "\(m)分钟"
        } else {
            return "\(s)秒"
        }
    }

    public static func short(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 {
            return "\(h)h \(m)m"
        }
        return "\(m)m"
    }
}

public enum TimeFormatter {
    private static let fullFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let timeOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    public static func timestamp(_ date: Date) -> String {
        isoFormatter.string(from: date)
    }

    public static func compact(_ date: Date) -> String {
        fullFormatter.string(from: date)
    }

    public static func range(_ start: Date, _ end: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(start, inSameDayAs: end) {
            return "\(fullFormatter.string(from: start)) ~ \(timeOnlyFormatter.string(from: end))"
        }
        return "\(fullFormatter.string(from: start)) ~ \(fullFormatter.string(from: end))"
    }
}

public enum ReportExporter {
    public static func toMarkdown(_ report: DiagnosticReport) -> String {
        var lines: [String] = []
        lines.append("# 电池与休眠诊断报告 (Battery Diag)")
        lines.append("")
        lines.append("- 生成时间：\(TimeFormatter.timestamp(report.generatedAt))")
        lines.append("- 分析范围：最近 \(report.windowHours) 小时")
        lines.append("- 系统版本：\(report.macOSVersion)")
        lines.append("")

        lines.append("## 1. 体检结论")
        lines.append("- **总评**：\(report.verdict.headline)")
        lines.append("- **电池硬件**：\(report.verdict.hardwareSummary)")
        lines.append("- **休眠分析**：\(report.verdict.sleepSummary)")
        if let suspect = report.verdict.topSuspect {
            lines.append("- **首要排查对象**：`\(suspect)`")
        }
        lines.append("")

        lines.append("## 2. 电池硬件与当前状态")
        let b = report.battery
        lines.append("| 指标 | 数值 |")
        lines.append("| :--- | :--- |")
        lines.append("| 当前电量 | \(b.currentPercent.map { "\($0)%" } ?? "未知")（\(b.chargingState.displayName)） |")
        lines.append("| 电源状态 | \(b.powerSource.displayName)\(b.adapterWatts.map { " (\($0)W)" } ?? "") |")
        if let sysH = b.systemHealthPercent {
            lines.append("| 系统最大容量（官方健康度） | \(String(format: "%.0f%%", sysH))（\(b.healthStatus.displayName)） |")
        }
        if let rawH = b.rawCapacityHealthPercent {
            lines.append("| 电芯实测容量比（底层估算） | \(String(format: "%.1f%%", rawH)) |")
        }
        if b.systemHealthPercent == nil && b.rawCapacityHealthPercent == nil {
            lines.append("| 电池健康度 | 未知 |")
        }
        lines.append("| 循环次数 | \(b.cycleCount.map { "\($0) 次" } ?? "未知") |")
        if let maxCap = b.maxCapacityMAh, let designCap = b.designCapacityMAh {
            lines.append("| 容量 | \(maxCap) / \(designCap) mAh |")
        }
        if let watts = b.powerWatts {
            lines.append("| 实时功率 | \(String(format: "%.2f W", watts)) |")
        }
        if let temp = b.temperatureCelsius {
            lines.append("| 电池温度 | \(String(format: "%.1f °C", temp)) |")
        }
        lines.append("")

        lines.append("## 3. 异常项与原因分析")
        if report.anomalies.isEmpty {
            lines.append("未检测到异常项。")
        } else {
            for (i, a) in report.anomalies.enumerated() {
                let badge = a.severity == .critical ? "🔴 严重" : (a.severity == .warning ? "🟠 警告" : "🔵 提示")
                lines.append("### \(i + 1). [\(badge)] \(a.title)")
                lines.append("- **详情**：\(a.detail)")
                lines.append("- **可能原因**：\(a.probableCause)")
                lines.append("- **处理建议**：\(a.recommendation)")
                lines.append("")
            }
        }

        lines.append("## 4. 休眠与充放电时间轴")
        if report.sessions.isEmpty {
            lines.append("暂无可解析的时间轴记录。")
        } else {
            lines.append("| 时间段 | 状态 | 时长 | 电量变化 | 暗唤醒 | 备注 |")
            lines.append("| :--- | :--- | :--- | :--- | :--- | :--- |")
            for s in report.sessions {
                let chargeStr: String
                if let sc = s.startCharge, let ec = s.endCharge {
                    let delta = ec - sc
                    let sign = delta > 0 ? "+" : ""
                    chargeStr = "\(sc)% → \(ec)% (\(sign)\(delta)%)"
                } else {
                    chargeStr = "-"
                }
                let flag = s.isAnomalous ? "⚠️ \(s.anomalySummary ?? "异常")" : (s.sleepBlockers.isEmpty ? "-" : "阻止休眠: \(s.sleepBlockers.joined(separator: ", "))")
                lines.append("| \(TimeFormatter.range(s.start, s.end)) | \(s.displayTitle) | \(DurationFormatter.short(s.durationSeconds)) | \(chargeStr) | \(s.darkWakeCount) | \(flag) |")
            }
        }
        lines.append("")

        lines.append("## 5. 当前正在阻止休眠的进程（Live Assertions）")
        let blockers = report.assertions.processAssertions.filter { $0.blocksSystemSleep }
        if blockers.isEmpty {
            lines.append("当前没有进程正在阻止系统休眠。")
        } else {
            for item in blockers {
                lines.append("- `\(item.processName)` (PID \(item.pid)) — `\(item.assertionType)` 已持续 \(DurationFormatter.format(item.durationSeconds))，原因：`\(item.reason)`")
            }
        }

        if !report.warnings.isEmpty {
            lines.append("")
            lines.append("## 6. 采集提醒")
            for w in report.warnings {
                lines.append("- \(w)")
            }
        }

        return lines.joined(separator: "\n")
    }

    public static func toJSON(_ report: DiagnosticReport) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(report)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
