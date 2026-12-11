import SwiftUI
import Charts
import BatteryDiagCore

struct InteractiveBatteryChart: View {
    let samples: [BatterySamplePoint]
    let sessions: [TimelineSession]
    let windowHours: Int

    @State private var hoveredSample: BatterySamplePoint?
    @State private var hoverLocationX: CGFloat = 0

    private static let tooltipDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let hourAxisFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let multiDayAxisFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("电量变化与状态趋势")
                        .font(.headline)
                    Text("移动鼠标至曲线上方可查看精确时间、电量与阻止休眠进程")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 12) {
                    LegendDot(color: AppTheme.positive, label: "充电")
                    LegendDot(color: AppTheme.sleepTone, label: "休眠")
                    LegendDot(color: AppTheme.activeTone, label: "使用")
                    LegendDot(color: AppTheme.warning, label: "暗唤醒")
                    LegendDot(color: AppTheme.critical, label: "阻止休眠")
                }
                .font(.caption)
            }

            if samples.count >= 2 {
                chartBody
            } else {
                VStack(spacing: 8) {
                    SoftIconBadge(icon: "chart.xyaxis.line", color: AppTheme.iconTone, size: 36)
                    Text("当前时间窗口内电量采样点较少，暂无法绘制趋势曲线")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 170)
            }
        }
        .elevatedCard(padding: 20)
    }

    private var chartBody: some View {
        GeometryReader { containerGeo in
            ZStack(alignment: .topLeading) {
                Chart {
                    // Clean shaded state bands for meaningful intervals (>= 10 min)
                    ForEach(sessions.filter { $0.durationSeconds >= 600 }) { s in
                        if s.kind == .sleepPrevented || s.kind == .charging || s.kind == .sleep {
                            RectangleMark(
                                xStart: .value("开始", s.start),
                                xEnd: .value("结束", s.end),
                                yStart: .value("底部", 0),
                                yEnd: .value("顶部", 100)
                            )
                            .foregroundStyle(s.kind.swiftUIColor.opacity(s.kind == .sleepPrevented ? 0.075 : 0.045))
                        }
                    }

                    // Soft gradient area under curve
                    ForEach(samples) { point in
                        AreaMark(
                            x: .value("时间", point.timestamp),
                            y: .value("电量", point.chargePercent)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [AppTheme.brand.opacity(0.16), AppTheme.brand.opacity(0.005)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("时间", point.timestamp),
                            y: .value("电量", point.chargePercent)
                        )
                        .foregroundStyle(AppTheme.brand)
                        .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    }

                    // Minimal anchor dots only on major transitions
                    ForEach(transitionSamples) { point in
                        PointMark(
                            x: .value("时间", point.timestamp),
                            y: .value("电量", point.chargePercent)
                        )
                        .foregroundStyle(point.state.swiftUIColor.opacity(0.9))
                        .symbolSize(point.state == .sleepPrevented ? 30 : 18)
                    }

                    // Interactive hover crosshair & highlighted marker
                    if let hovered = hoveredSample {
                        RuleMark(x: .value("选中时间", hovered.timestamp))
                            .foregroundStyle(Color.primary.opacity(0.22))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))

                        PointMark(
                            x: .value("选中时间", hovered.timestamp),
                            y: .value("选中电量", hovered.chargePercent)
                        )
                        .foregroundStyle(hovered.state.swiftUIColor)
                        .symbolSize(88)

                        PointMark(
                            x: .value("选中时间", hovered.timestamp),
                            y: .value("选中电量", hovered.chargePercent)
                        )
                        .foregroundStyle(.white)
                        .symbolSize(26)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(Color.primary.opacity(0.07))
                        AxisValueLabel {
                            if let pct = val.as(Int.self) {
                                Text("\(pct)%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: windowHours <= 24 ? 6 : 5)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(Color.primary.opacity(0.05))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(windowHours <= 24
                                     ? Self.hourAxisFormatter.string(from: date)
                                     : Self.multiDayAxisFormatter.string(from: date))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    let plotOriginX = geo[proxy.plotAreaFrame].origin.x
                                    let xInPlot = location.x - plotOriginX
                                    guard xInPlot >= 0, xInPlot <= proxy.plotAreaSize.width,
                                          let date: Date = proxy.value(atX: xInPlot) else {
                                        hoveredSample = nil
                                        return
                                    }
                                    hoveredSample = nearestSample(to: date)
                                    hoverLocationX = location.x
                                case .ended:
                                    hoveredSample = nil
                                }
                            }
                    }
                }

                if let hovered = hoveredSample {
                    hoverTooltip(for: hovered)
                        .offset(x: clampedTooltipX(containerWidth: containerGeo.size.width), y: 6)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
        .frame(height: 215)
    }

    private var transitionSamples: [BatterySamplePoint] {
        guard samples.count > 12 else { return samples }
        var kept: [BatterySamplePoint] = []
        var lastKeptTime: Date?
        let minGapSeconds: TimeInterval = max(2400, TimeInterval(windowHours * 3600) / 10.0)

        for (idx, p) in samples.enumerated() {
            let isEdge = (idx == 0 || idx == samples.count - 1)
            let prev = idx > 0 ? samples[idx - 1] : nil
            let bigChargeJump = prev != nil && abs(prev!.chargePercent - p.chargePercent) >= 10
            let enteredBlocked = prev != nil && prev!.state != .sleepPrevented && p.state == .sleepPrevented
            let farEnough = lastKeptTime.map { p.timestamp.timeIntervalSince($0) >= minGapSeconds } ?? true

            if isEdge || enteredBlocked || (farEnough && bigChargeJump) {
                kept.append(p)
                lastKeptTime = p.timestamp
            }
        }
        return kept
    }

    private func nearestSample(to date: Date) -> BatterySamplePoint? {
        guard !samples.isEmpty else { return nil }
        var low = 0
        var high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].timestamp < date {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low > 0 {
            let prev = samples[low - 1]
            let curr = samples[low]
            return abs(prev.timestamp.timeIntervalSince(date)) < abs(curr.timestamp.timeIntervalSince(date)) ? prev : curr
        }
        return samples[low]
    }

    private func clampedTooltipX(containerWidth: CGFloat) -> CGFloat {
        let tooltipWidth: CGFloat = 224
        let preferred = hoverLocationX + 14
        if preferred + tooltipWidth > containerWidth - 8 {
            return max(8, hoverLocationX - tooltipWidth - 14)
        }
        return max(8, preferred)
    }

    private func hoverTooltip(for sample: BatterySamplePoint) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(Self.tooltipDateFormatter.string(from: sample.timestamp))
                    .font(.caption.weight(.semibold).monospacedDigit())
                Spacer()
                Text("\(sample.chargePercent)%")
                    .font(.callout.bold().monospacedDigit())
                    .foregroundStyle(sample.state.swiftUIColor)
            }

            HStack(spacing: 5) {
                Circle()
                    .fill(sample.state.swiftUIColor)
                    .frame(width: 6.5, height: 6.5)
                Text(sample.state.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(sample.powerSource.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !sample.blockerProcesses.isEmpty {
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "lock")
                        .font(.system(size: 9))
                        .foregroundStyle(AppTheme.critical)
                        .padding(.top, 2)
                    Text("嫌疑进程：\(sample.blockerProcesses.prefix(2).joined(separator: "、"))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(AppTheme.critical)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 224, alignment: .leading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .shadow(color: Color.black.opacity(0.10), radius: 10, x: 0, y: 4)
    }
}
