import SwiftUI
import BatteryDiagCore

struct OverviewView: View {
    let report: DiagnosticReport
    let onJumpToTab: (SidebarTab) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // 1. Clean Borderless Verdict Hero Card
                verdictCard

                // 2. Unified Cohesive KPI Metrics Strip
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ], spacing: 14) {
                    MetricCard(
                        title: "当前电量",
                        value: report.battery.currentPercent.map { "\($0)%" } ?? "—",
                        subtitle: batteryPowerSubtitle,
                        icon: report.battery.powerSource == .ac ? "bolt" : "battery.75"
                    )

                    Button {
                        onJumpToTab(.hardware)
                    } label: {
                        MetricCard(
                            title: report.battery.systemHealthPercent != nil ? "系统最大容量" : "电芯实测容量",
                            value: report.battery.healthPercent.map {
                                $0.rounded() == $0 ? String(format: "%.0f%%", $0) : String(format: "%.1f%%", $0)
                            } ?? "—",
                            subtitle: healthSubtitle,
                            icon: "heart",
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)

                    let warnCount = report.anomalies.filter { $0.severity >= .warning }.count
                    Button {
                        onJumpToTab(.anomalies)
                    } label: {
                        MetricCard(
                            title: "检测异常项",
                            value: "\(warnCount)",
                            subtitle: report.anomalies.isEmpty ? "一切正常" : "共 \(report.anomalies.count) 条建议",
                            icon: "exclamationmark.circle",
                            valueColor: warnCount > 0 ? AppTheme.critical : .primary,
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)

                    let liveBlockers = report.assertions.processAssertions.filter { $0.blocksSystemSleep }
                    Button {
                        onJumpToTab(.live)
                    } label: {
                        MetricCard(
                            title: "当前防休眠锁",
                            value: "\(liveBlockers.count)",
                            subtitle: liveBlockers.first.map { "最长：\($0.processName)" } ?? "无进程阻止休眠",
                            icon: "lock",
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                }

                // 3. Interactive Hover Battery & Sleep Chart
                InteractiveBatteryChart(
                    samples: report.batterySamples,
                    sessions: report.sessions,
                    windowHours: report.windowHours
                )

                // 4. Key Anomalies Preview Card
                topAnomaliesSection

                // 5. Collector Warnings (if any)
                if !report.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("采集提示", systemImage: "info.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.warning)
                        ForEach(report.warnings, id: \.self) { w in
                            Text("• \(w)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .elevatedCard(padding: 16, tint: AppTheme.warning)
                }
            }
            .padding(22)
        }
    }

    private var verdictCard: some View {
        let tone: Color = {
            switch report.verdict.overallSeverity {
            case .critical: return AppTheme.critical
            case .warning: return AppTheme.warning
            case .info: return AppTheme.positive
            }
        }()

        let icon: String = {
            switch report.verdict.overallSeverity {
            case .critical: return "exclamationmark.circle"
            case .warning: return "exclamationmark.triangle"
            case .info: return "checkmark.circle"
            }
        }()

        return HStack(alignment: .center, spacing: 16) {
            SoftIconBadge(icon: icon, color: tone, size: 44)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(report.verdict.headline)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                }

                Text(report.verdict.hardwareSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(report.verdict.sleepSummary)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }

            Spacer(minLength: 14)

            HStack(spacing: 8) {
                if !report.anomalies.isEmpty {
                    Button("异常详情") {
                        onJumpToTab(.anomalies)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                Button("查看时间线") {
                    onJumpToTab(.timeline)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .elevatedCard(padding: 20, tint: report.verdict.overallSeverity == .info ? nil : tone)
    }

    private var batteryPowerSubtitle: String {
        var parts = [report.battery.chargingState.displayName]
        if let w = report.battery.powerWatts {
            parts.append(String(format: "%.1fW", abs(w)))
        }
        if let t = report.battery.temperatureCelsius {
            parts.append(String(format: "%.1f°C", t))
        }
        return parts.joined(separator: " · ")
    }

    private var healthSubtitle: String {
        var parts = [report.battery.healthStatus.displayName]
        if let cycles = report.battery.cycleCount {
            parts.append("循环 \(cycles) 次")
        }
        return parts.joined(separator: " · ")
    }

    private var topAnomaliesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("关键异常与原因速览")
                    .font(.headline)
                Spacer()
                if !report.anomalies.isEmpty {
                    Button("查看全部 (\(report.anomalies.count))") {
                        onJumpToTab(.anomalies)
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }

            if report.anomalies.isEmpty {
                HStack(spacing: 12) {
                    SoftIconBadge(icon: "checkmark.circle", color: AppTheme.positive, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("未检测到异常掉电或阻止休眠事件")
                            .font(.callout.weight(.medium))
                        Text("在当前分析时间窗口内，电池与休眠表现良好。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(report.anomalies.prefix(3).enumerated()), id: \.element.id) { idx, item in
                        Button {
                            onJumpToTab(.anomalies)
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                StatusPill(text: item.severity.displayName, color: item.severity.swiftUIColor)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(item.probableCause)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if let ts = item.timestamp {
                                    Text(TimeFormatter.compact(ts))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < min(report.anomalies.count, 3) - 1 {
                            Divider().opacity(0.6)
                        }
                    }
                }
            }
        }
        .elevatedCard(padding: 20)
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    var valueColor: Color = .primary
    var showsChevron: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                SoftIconBadge(icon: icon, color: AppTheme.iconTone, size: 28)
            }

            Text(value)
                .font(.system(size: 27, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueColor)

            HStack(spacing: 4) {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if showsChevron {
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevatedCard(padding: 16)
    }
}

struct LegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color.opacity(0.85)).frame(width: 6.5, height: 6.5)
            Text(label).foregroundStyle(.secondary)
        }
    }
}
