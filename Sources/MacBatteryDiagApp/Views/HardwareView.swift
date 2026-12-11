import SwiftUI
import BatteryDiagCore

struct HardwareView: View {
    let battery: BatteryHardwareInfo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                VStack(alignment: .leading, spacing: 3) {
                    Text("电池硬件与实时电气参数")
                        .font(.title2.weight(.semibold))
                    Text("独立展示系统官方健康度、底层电芯实测容量、循环寿命与实时充放电指标")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 1. Official vs Raw Health Side-by-Side Comparison
                HStack(alignment: .top, spacing: 16) {
                    officialHealthCard
                    rawCapacityCard
                }

                // 2. Cycle Count Progress Card
                cycleLifeCard

                // 3. Real-time Electrical Telemetry Grid
                VStack(alignment: .leading, spacing: 12) {
                    Text("实时电气与充放电状态")
                        .font(.headline)

                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 14),
                        GridItem(.flexible(), spacing: 14),
                        GridItem(.flexible(), spacing: 14)
                    ], spacing: 14) {
                        TelemetryCard(
                            title: "当前电量",
                            value: battery.currentPercent.map { "\($0)%" } ?? "—",
                            detail: battery.currentCapacityMAh.map { "剩余 \($0) mAh" } ?? battery.chargingState.displayName,
                            icon: battery.powerSource == .ac ? "bolt" : "battery.75"
                        )

                        TelemetryCard(
                            title: "实时功率",
                            value: battery.powerWatts.map { String(format: "%.1f W", abs($0)) } ?? "—",
                            detail: powerDirectionText,
                            icon: "flame"
                        )

                        TelemetryCard(
                            title: "电池温度",
                            value: battery.temperatureCelsius.map { String(format: "%.1f °C", $0) } ?? "—",
                            detail: temperatureHint,
                            icon: "thermometer.medium"
                        )

                        TelemetryCard(
                            title: "实时电压",
                            value: battery.voltageMV.map { String(format: "%.2f V", Double($0) / 1000.0) } ?? "—",
                            detail: battery.voltageMV.map { "\($0) mV" } ?? "暂无数据",
                            icon: "bolt.circle"
                        )

                        TelemetryCard(
                            title: "实时电流",
                            value: battery.amperageMA.map { "\($0) mA" } ?? "—",
                            detail: (battery.amperageMA ?? 0) >= 0 ? "正向输入电流" : "电池放电电流",
                            icon: "waveform.path.ecg"
                        )

                        TelemetryCard(
                            title: "电源适配器",
                            value: battery.adapterWatts.map { "\($0) W" } ?? (battery.powerSource == .ac ? "已连接" : "未连接"),
                            detail: remainingTimeText,
                            icon: "powerplug"
                        )
                    }
                }

                // 4. Hardware Specification Details Table
                hardwareDetailsTable

                // 5. Clear Explanation Box
                explanationCard
            }
            .padding(22)
        }
    }

    // MARK: - Health Cards

    private var officialHealthCard: some View {
        let accent: Color = {
            switch battery.healthStatus {
            case .healthy: return AppTheme.positive
            case .aging: return AppTheme.warning
            case .serviceRecommended: return AppTheme.critical
            case .unknown: return .secondary
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("系统最大容量（官方健康度）")
                        .font(.subheadline.weight(.semibold))
                    Text("口径与「系统设置 → 电池」完全一致")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusPill(text: battery.conditionText ?? battery.healthStatus.displayName, color: accent)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(battery.systemHealthPercent.map { String(format: "%.0f%%", $0) } ?? "未获取")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)

                Text("系统硬件报告")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if let pct = battery.systemHealthPercent {
                ProgressBarView(progress: min(1.0, pct / 100.0), color: AppTheme.brand)
            }

            Text("以 Apple 官方健康管理算法为准，判断是否需要更换电池请看此数值。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevatedCard(padding: 20)
    }

    private var rawCapacityCard: some View {
        let ratio = battery.rawCapacityHealthPercent

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("电芯实测容量比（底层传感器）")
                        .font(.subheadline.weight(.semibold))
                    Text("AppleRawMaxCapacity ÷ DesignCapacity")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusPill(text: "实时估算", color: AppTheme.iconTone)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ratio.map { String(format: "%.1f%%", $0) } ?? "未获取")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)

                if let maxCap = battery.maxCapacityMAh, let designCap = battery.designCapacityMAh {
                    Text("\(maxCap) / \(designCap) mAh")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            if let pct = ratio {
                ProgressBarView(progress: min(1.0, pct / 100.0), color: AppTheme.iconTone.opacity(0.75))
            }

            Text("底层电芯芯片当前估算值，受电池健康管理与温度校准影响，常比官方值浮动 1%～4%。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevatedCard(padding: 20)
    }

    // MARK: - Cycle Life Card

    private var cycleLifeCard: some View {
        let cycles = battery.cycleCount ?? 0
        let limit = max(1, battery.designCycleLimit)
        let progress = min(1.0, Double(cycles) / Double(limit))
        let remaining = max(0, limit - cycles)
        let barColor: Color = progress < 0.5 ? AppTheme.brand : (progress < 0.8 ? AppTheme.warning : AppTheme.critical)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                SoftIconBadge(icon: "arrow.triangle.2.circlepath", color: AppTheme.iconTone, size: 30)
                Text("电池循环寿命")
                    .font(.headline)
                Spacer()
                if let c = battery.cycleCount {
                    Text("\(c) / \(limit) 次")
                        .font(.callout.weight(.semibold).monospacedDigit())
                } else {
                    Text("未获取")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            ProgressBarView(progress: progress, color: barColor, height: 8)

            HStack {
                Text(battery.cycleCount != nil
                     ? "已使用参考循环寿命的 \(String(format: "%.1f%%", progress * 100))（距离 \(limit) 次上限还剩约 \(remaining) 次）"
                     : "暂未能从硬件读取循环次数")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let c = battery.cycleCount {
                    Text(c < 300 ? "轻度使用" : (c < 700 ? "正常消耗" : "高频使用"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(barColor)
                }
            }
        }
        .elevatedCard(padding: 20)
    }

    // MARK: - Hardware Specs Table

    private var hardwareDetailsTable: some View {
        let rows: [(String, String, String)] = [
            ("电池状态（Condition）", battery.conditionText ?? battery.healthStatus.displayName, "系统硬件自检状态"),
            ("循环次数（CycleCount）", battery.cycleCount.map { "\($0) 次" } ?? "—", "累计完整充放电周期"),
            ("出厂设计容量（DesignCapacity）", battery.designCapacityMAh.map { "\($0) mAh" } ?? "—", "电池标称出厂设计容量"),
            ("底层满充容量（AppleRawMaxCapacity）", battery.maxCapacityMAh.map { "\($0) mAh" } ?? "—", "电芯芯片当前实测满充容量"),
            ("标称满充容量（NominalChargeCapacity）", battery.nominalCapacityMAh.map { "\($0) mAh" } ?? "—", "系统平滑后的可用满充容量"),
            ("当前电池型号（DeviceName）", battery.deviceName ?? "AppleSmartBattery", "硬件识别名"),
            ("当前屏幕盖状态（AppleClamshellState）", lidStateText, "实时传感器读数")
        ]

        return VStack(alignment: .leading, spacing: 12) {
            Text("硬件原始参数明细")
                .font(.headline)

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                    HStack {
                        Text(row.0)
                            .font(.callout)
                            .frame(width: 265, alignment: .leading)
                        Text(row.1)
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .frame(width: 140, alignment: .leading)
                        Text(row.2)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                    .padding(.horizontal, 6)

                    if idx < rows.count - 1 {
                        Divider().opacity(0.55)
                    }
                }
            }
        }
        .elevatedCard(padding: 20)
    }

    // MARK: - Explanation Card

    private var explanationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SoftIconBadge(icon: "info.circle", color: AppTheme.iconTone, size: 26)
                Text("口径说明：为什么「系统最大容量」和「电芯实测容量比」会不一样？")
                    .font(.subheadline.weight(.semibold))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("1. 系统最大容量（官方健康度）：直接读取系统硬件报告，与「系统设置 → 电池」完全一致。Apple 新电池出厂时实际容量往往高于额定设计值，因此即使略有波动仍会显示 100%。")
                Text("2. 电芯实测容量比（底层传感器）：由底层 AppleRawMaxCapacity ÷ DesignCapacity 实时算出。系统开启「电池健康管理」时可能会软件微调峰值电压以延缓老化，导致该值比官方值略低 1%～4%，并非电池损坏。")
                Text("3. 体检异常结论 vs 电池硬件：总览中的「严重异常」针对的是软件阻止休眠或夜间漏电（如后台进程卡死），并不代表电池硬件损坏。")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevatedCard(padding: 18)
    }

    // MARK: - Helpers

    private var powerDirectionText: String {
        switch battery.chargingState {
        case .charging: return "正在为电池充电"
        case .discharging: return "电池正在放电供电"
        case .charged: return "已充满，电源直供"
        case .acNotCharging: return "已插电（暂停充电/优化充电中）"
        case .unknown: return "状态未知"
        }
    }

    private var temperatureHint: String {
        guard let t = battery.temperatureCelsius else { return "暂无温度传感器数据" }
        if t < 15 { return "偏冷（低温会暂时降低可用容量）" }
        if t <= 35 { return "温度舒适，处于理想区间" }
        if t <= 42 { return "略微偏热（高负载或快充中）" }
        return "温度偏高，建议改善散热"
    }

    private var remainingTimeText: String {
        if let mins = battery.timeRemainingMinutes, mins > 0 {
            let h = mins / 60
            let m = mins % 60
            return battery.chargingState == .charging ? "约 \(h)小时\(m)分充满" : "预计可用 \(h)小时\(m)分"
        }
        return battery.chargingState.displayName
    }

    private var lidStateText: String {
        guard let closed = battery.isClamshellClosedNow else { return "未检测到（或台式机）" }
        return closed ? "合盖（外接显示模式）" : "开盖"
    }
}

private struct TelemetryCard: View {
    let title: String
    let value: String
    let detail: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                SoftIconBadge(icon: icon, color: AppTheme.iconTone, size: 28)
            }
            Text(value)
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevatedCard(padding: 16, cornerRadius: 14)
    }
}

private struct ProgressBarView: View {
    let progress: Double
    let color: Color
    var height: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.065))
                Capsule()
                    .fill(color)
                    .frame(width: max(6, geo.size.width * CGFloat(max(0, min(1, progress)))))
            }
        }
        .frame(height: height)
    }
}
