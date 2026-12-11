import Foundation
import BatteryDiagCore

private struct CLIOptions {
    var windowHours: Int = 72
    var format: OutputFormat = .pretty
    var useDemo: Bool = false
    var useColor: Bool = isatty(STDOUT_FILENO) != 0
    var showHelp: Bool = false

    enum OutputFormat {
        case pretty
        case markdown
        case json
    }

    static func parse(_ args: [String]) -> CLIOptions {
        var opts = CLIOptions()
        var idx = 1
        while idx < args.count {
            let arg = args[idx]
            switch arg {
            case "-h", "--help":
                opts.showHelp = true
            case "--demo":
                opts.useDemo = true
            case "--markdown", "--md":
                opts.format = .markdown
            case "--json":
                opts.format = .json
            case "--no-color":
                opts.useColor = false
            case "--hours":
                if idx + 1 < args.count, let h = Int(args[idx + 1]), h > 0 {
                    opts.windowHours = h
                    idx += 1
                }
            case "--days":
                if idx + 1 < args.count, let d = Int(args[idx + 1]), d > 0 {
                    opts.windowHours = d * 24
                    idx += 1
                }
            default:
                break
            }
            idx += 1
        }
        return opts
    }
}

private enum ANSI {
    static func wrap(_ text: String, _ code: String, enabled: Bool) -> String {
        enabled ? "\u{001B}[\(code)m\(text)\u{001B}[0m" : text
    }
    static func bold(_ s: String, _ c: Bool) -> String { wrap(s, "1", enabled: c) }
    static func dim(_ s: String, _ c: Bool) -> String { wrap(s, "2", enabled: c) }
    static func red(_ s: String, _ c: Bool) -> String { wrap(s, "31;1", enabled: c) }
    static func yellow(_ s: String, _ c: Bool) -> String { wrap(s, "33;1", enabled: c) }
    static func green(_ s: String, _ c: Bool) -> String { wrap(s, "32;1", enabled: c) }
    static func cyan(_ s: String, _ c: Bool) -> String { wrap(s, "36;1", enabled: c) }
    static func blue(_ s: String, _ c: Bool) -> String { wrap(s, "34;1", enabled: c) }
}

private func printHelp() {
    print("""
    battery-diag — 极致轻量的电池与休眠诊断工具

    用法:
      battery-diag [选项]

    选项:
      --hours <N>      分析最近 N 小时的电源日志（默认: 72）
      --days <N>       分析最近 N 天的电源日志（等价于 --hours N*24）
      --markdown, --md 导出 Markdown 诊断报告
      --json           导出 JSON 结构化数据
      --no-color       禁用终端颜色输出
      -h, --help       显示帮助信息
    """)
}

private func renderPretty(_ report: DiagnosticReport, color: Bool) {
    print("")
    print(ANSI.bold("================================================================", color))
    print(ANSI.cyan("  电池与休眠诊断报告  (Battery Diag)", color))
    print(ANSI.dim("  时间窗口: 最近 \(report.windowHours) 小时 | 生成时间: \(TimeFormatter.timestamp(report.generatedAt))", color))
    print(ANSI.bold("================================================================", color))
    print("")

    // 1. Verdict
    let headlineColored: String
    switch report.verdict.overallSeverity {
    case .critical: headlineColored = ANSI.red("● \(report.verdict.headline)", color)
    case .warning:  headlineColored = ANSI.yellow("● \(report.verdict.headline)", color)
    case .info:     headlineColored = ANSI.green("● \(report.verdict.headline)", color)
    }
    print(ANSI.bold("【体检结论】", color))
    print("  \(headlineColored)")
    print("  电池硬件: \(report.verdict.hardwareSummary)")
    print("  休眠分析: \(report.verdict.sleepSummary)")
    print("")

    // 2. Battery Hardware
    let b = report.battery
    print(ANSI.bold("【电池硬件状态】", color))
    let pctStr = b.currentPercent.map { "\($0)%" } ?? "未知"
    let healthStr = b.healthPercent.map { String(format: "%.1f%% (%@)", $0, b.healthStatus.displayName) } ?? "未知"
    let cycleStr = b.cycleCount.map { "\($0) 次" } ?? "未知"
    let capStr = (b.maxCapacityMAh != nil && b.designCapacityMAh != nil)
        ? "\(b.maxCapacityMAh!) / \(b.designCapacityMAh!) mAh"
        : "未知"
    print("  当前电量: \(pctStr) (\(b.chargingState.displayName) / \(b.powerSource.displayName))")
    print("  健康度:   \(healthStr)   循环次数: \(cycleStr)   容量: \(capStr)")
    var extra: [String] = []
    if let w = b.powerWatts { extra.append(String(format: "实时功率 %.2fW", w)) }
    if let t = b.temperatureCelsius { extra.append(String(format: "温度 %.1f°C", t)) }
    if let aw = b.adapterWatts { extra.append("适配器 \(aw)W") }
    if !extra.isEmpty {
        print("  运行参数: \(extra.joined(separator: " | "))")
    }
    print("")

    // 3. Anomalies
    print(ANSI.bold("【异常项与可能原因】(\(report.anomalies.count))", color))
    if report.anomalies.isEmpty {
        print("  " + ANSI.green("未发现异常耗电或阻止休眠项。", color))
    } else {
        for (idx, a) in report.anomalies.enumerated() {
            let tag: String
            switch a.severity {
            case .critical: tag = ANSI.red("[严重]", color)
            case .warning:  tag = ANSI.yellow("[警告]", color)
            case .info:     tag = ANSI.blue("[提示]", color)
            }
            print("  \(idx + 1). \(tag) \(ANSI.bold(a.title, color))")
            print("     详情: \(a.detail)")
            print("     原因: \(a.probableCause)")
            print("     建议: \(ANSI.cyan(a.recommendation, color))")
            print("")
        }
    }

    // 4. Timeline
    print(ANSI.bold("【充放电与休眠时间轴】(\(report.sessions.count) 段)", color))
    if report.sessions.isEmpty {
        print("  暂无可用时间轴记录。")
    } else {
        for s in report.sessions {
            let timeRange = TimeFormatter.range(s.start, s.end)
            let dur = DurationFormatter.short(s.durationSeconds)
            let chargeText: String
            if let sc = s.startCharge, let ec = s.endCharge {
                let d = ec - sc
                let sign = d > 0 ? "+" : ""
                chargeText = "\(sc)%→\(ec)% (\(sign)\(d)%)"
            } else {
                chargeText = "-"
            }

            let kindLabel: String
            switch s.kind {
            case .charging:        kindLabel = ANSI.green("充电/插电  ", color)
            case .sleep:           kindLabel = ANSI.blue("休眠       ", color)
            case .activeOnBattery: kindLabel = ANSI.dim("电池使用   ", color)
            case .darkWake:        kindLabel = ANSI.yellow("暗唤醒     ", color)
            case .sleepPrevented:  kindLabel = ANSI.red("阻止休眠!  ", color)
            }

            var line = "  \(timeRange)  \(kindLabel) \(dur.padding(toLength: 8, withPad: " ", startingAt: 0)) \(chargeText.padding(toLength: 17, withPad: " ", startingAt: 0))"
            if s.darkWakeCount > 0 {
                line += " 暗唤醒:\(s.darkWakeCount)"
            }
            if s.isAnomalous {
                line += " " + ANSI.red("⚠ \(s.anomalySummary ?? "异常")", color)
            } else if !s.sleepBlockers.isEmpty {
                line += " " + ANSI.yellow("[阻止: \(s.sleepBlockers.joined(separator: ", "))]", color)
            }
            print(line)
        }
    }
    print("")

    // 5. Live Assertions
    let liveBlockers = report.assertions.processAssertions.filter { $0.blocksSystemSleep }
    print(ANSI.bold("【当前正在阻止休眠的进程】(\(liveBlockers.count))", color))
    if liveBlockers.isEmpty {
        print("  " + ANSI.green("当前没有进程持有防休眠锁。", color))
    } else {
        for item in liveBlockers {
            let dur = DurationFormatter.format(item.durationSeconds)
            let proc = item.durationSeconds >= 1800 ? ANSI.red("\(item.processName) (PID \(item.pid))", color) : ANSI.yellow("\(item.processName) (PID \(item.pid))", color)
            print("  • \(proc) — \(item.assertionType) 已持续 \(dur)")
            if !item.reason.isEmpty {
                print("    原因: \(ANSI.dim(item.reason, color))")
            }
        }
    }

    if !report.warnings.isEmpty {
        print("")
        print(ANSI.yellow("【采集提示】", color))
        for w in report.warnings {
            print("  ! \(w)")
        }
    }
    print("")
}

// Entry Point
private let options = CLIOptions.parse(CommandLine.arguments)
if options.showHelp {
    printHelp()
    exit(0)
}

let engine = DiagnosticEngine()
let report: DiagnosticReport
if options.useDemo {
    let raw = SampleDataProvider.notificationWidgetStuckScenario()
    report = engine.analyze(raw: raw, windowHours: options.windowHours)
} else {
    report = engine.run(windowHours: options.windowHours)
}

switch options.format {
case .pretty:
    renderPretty(report, color: options.useColor)
case .markdown:
    print(ReportExporter.toMarkdown(report))
case .json:
    do {
        print(try ReportExporter.toJSON(report))
    } catch {
        fputs("JSON 编码失败: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
