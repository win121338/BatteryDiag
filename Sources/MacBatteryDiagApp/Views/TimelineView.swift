import SwiftUI
import BatteryDiagCore

private enum TimelineFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case anomaliesOnly = "仅看异常"
    case sleepAndBlocked = "休眠 / 阻断"
    case charging = "充电"

    var id: String { rawValue }
}

private struct DayGroup: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let sessions: [TimelineSession]
}

struct TimelineView: View {
    let sessions: [TimelineSession]
    let samples: [BatterySamplePoint]
    let windowHours: Int

    @State private var filter: TimelineFilter = .all
    @State private var expandedSessionIds: Set<String> = []
    @State private var hoveredStripSession: TimelineSession?

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let dayHeaderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日 EEEE"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    private var filteredSessions: [TimelineSession] {
        switch filter {
        case .all:
            return sessions
        case .anomaliesOnly:
            return sessions.filter { $0.isAnomalous }
        case .sleepAndBlocked:
            return sessions.filter { $0.kind == .sleep || $0.kind == .sleepPrevented || $0.kind == .darkWake }
        case .charging:
            return sessions.filter { $0.kind == .charging }
        }
    }

    private var dayGroups: [DayGroup] {
        let newestFirst = filteredSessions.reversed()
        var orderedKeys: [String] = []
        var grouped: [String: [TimelineSession]] = [:]

        for s in newestFirst {
            let key = Self.dayKeyFormatter.string(from: s.start)
            if grouped[key] == nil {
                orderedKeys.append(key)
                grouped[key] = []
            }
            grouped[key]?.append(s)
        }

        let cal = Calendar.current
        return orderedKeys.compactMap { key -> DayGroup? in
            guard let items = grouped[key], let first = items.first else { return nil }
            let dayPrefix: String
            if cal.isDateInToday(first.start) {
                dayPrefix = "今天 · "
            } else if cal.isDateInYesterday(first.start) {
                dayPrefix = "昨天 · "
            } else {
                dayPrefix = ""
            }
            let title = dayPrefix + Self.dayHeaderFormatter.string(from: first.start)
            let anomalyCount = items.filter { $0.isAnomalous }.count
            let subtitle = anomalyCount > 0 ? "\(items.count) 段记录 · \(anomalyCount) 项异常" : "\(items.count) 段记录"
            return DayGroup(id: key, title: title, subtitle: subtitle, sessions: items)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header + Filter Bar
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("充放电与休眠时间线")
                            .font(.title2.weight(.semibold))
                        Text("按天分组呈现充电、休眠与阻止休眠区间，正常段自动合并，点击任意行可展开明细")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("筛选", selection: $filter) {
                        ForEach(TimelineFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 340)
                }

                // 1. Summary Strip
                summaryStrip

                // 2. Proportional Visual Timeline Strip
                if !sessions.isEmpty {
                    proportionalTimelineCard
                }

                // 3. Day-Grouped Connected Vertical Timeline
                if dayGroups.isEmpty {
                    VStack(spacing: 10) {
                        SoftIconBadge(icon: "clock", color: AppTheme.iconTone, size: 40)
                        Text("当前筛选条件下暂无时间线记录")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .elevatedCard()
                } else {
                    ForEach(dayGroups) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(group.title)
                                    .font(.headline)
                                Spacer()
                                Text(group.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                ForEach(Array(group.sessions.enumerated()), id: \.element.id) { idx, session in
                                    TimelineNodeRow(
                                        session: session,
                                        isFirst: idx == 0,
                                        isLast: idx == group.sessions.count - 1,
                                        isExpanded: expandedSessionIds.contains(session.id),
                                        onToggleExpand: {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                if expandedSessionIds.contains(session.id) {
                                                    expandedSessionIds.remove(session.id)
                                                } else {
                                                    expandedSessionIds.insert(session.id)
                                                }
                                            }
                                        }
                                    )
                                }
                            }
                            .elevatedCard(padding: 16)
                        }
                    }
                }
            }
            .padding(22)
        }
    }

    // MARK: - Summary Strip

    private var summaryStrip: some View {
        let totalSleep = sessions.filter { $0.kind == .sleep }.reduce(0.0) { $0 + $1.durationSeconds }
        let totalCharge = sessions.filter { $0.kind == .charging }.reduce(0.0) { $0 + $1.durationSeconds }
        let blockedTotal = sessions.filter { $0.kind == .sleepPrevented }.reduce(0.0) { $0 + $1.durationSeconds }
        let anomalyCount = sessions.filter { $0.isAnomalous }.count
        let worstSleepRate = sessions
            .filter { $0.kind == .sleep || $0.kind == .sleepPrevented }
            .compactMap { $0.drainRatePerHour }
            .max()

        return LazyVGrid(columns: [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ], spacing: 14) {
            MiniStatCard(title: "累计休眠", value: DurationFormatter.short(totalSleep), icon: "moon")
            MiniStatCard(title: "累计充电", value: DurationFormatter.short(totalCharge), icon: "bolt")
            MiniStatCard(
                title: "疑似阻断休眠",
                value: blockedTotal > 0 ? DurationFormatter.short(blockedTotal) : "0m",
                icon: "exclamationmark.circle",
                valueColor: blockedTotal > 0 ? AppTheme.critical : .primary
            )
            MiniStatCard(
                title: "最高休眠掉电",
                value: worstSleepRate.map { String(format: "%.1f%%/h", $0) } ?? "正常",
                icon: "flame",
                valueColor: anomalyCount > 0 ? AppTheme.critical : .primary
            )
        }
    }

    // MARK: - Proportional Visual Timeline Bar

    private var proportionalTimelineCard: some View {
        let totalDuration = max(1, sessions.reduce(0.0) { $0 + max(60, $1.durationSeconds) })

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("状态分布总览（近 \(windowHours) 小时）")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()
                Spacer(minLength: 8)
                if let hovered = hoveredStripSession {
                    HStack(spacing: 8) {
                        StatusPill(text: hovered.displayTitle, color: hovered.kind.swiftUIColor)
                        Text(TimeFormatter.range(hovered.start, hovered.end))
                            .font(.caption.monospacedDigit())
                        Text(DurationFormatter.short(hovered.durationSeconds))
                            .font(.caption.weight(.semibold).monospacedDigit())
                        if let sc = hovered.startCharge, let ec = hovered.endCharge {
                            let d = ec - sc
                            Text("\(sc)% → \(ec)% (\(d > 0 ? "+\(d)" : "\(d)")%)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(d > 0 ? AppTheme.positive : (hovered.isAnomalous ? AppTheme.critical : .secondary))
                        }
                        if !hovered.sleepBlockers.isEmpty {
                            Text(hovered.sleepBlockers.prefix(2).joined(separator: " / "))
                                .font(.caption2.monospaced())
                                .foregroundStyle(AppTheme.critical)
                                .lineLimit(1)
                        }
                    }
                    .lineLimit(1)
                } else {
                    Text("悬停色块可快速预览时段、电量变化与嫌疑进程")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(height: 26, alignment: .center)

            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(sessions) { s in
                        let fraction = max(60, s.durationSeconds) / totalDuration
                        let blockWidth = max(4, (geo.size.width - CGFloat(sessions.count) * 2) * CGFloat(fraction))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(s.kind.swiftUIColor.opacity(hoveredStripSession?.id == s.id ? 0.95 : 0.72))
                            .frame(width: blockWidth)
                            .onHover { hovering in
                                hoveredStripSession = hovering ? s : (hoveredStripSession?.id == s.id ? nil : hoveredStripSession)
                            }
                    }
                }
            }
            .frame(height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            HStack(spacing: 14) {
                LegendDot(color: AppTheme.positive, label: "充电 / 插电")
                LegendDot(color: AppTheme.sleepTone, label: "休眠")
                LegendDot(color: AppTheme.activeTone, label: "电池使用")
                LegendDot(color: AppTheme.critical, label: "阻止休眠")
                Spacer()
                if let first = sessions.first, let last = sessions.last {
                    Text("\(TimeFormatter.compact(first.start))  →  \(TimeFormatter.compact(last.end))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption)
        }
        .elevatedCard(padding: 18)
    }
}

private struct MiniStatCard: View {
    let title: String
    let value: String
    let icon: String
    var valueColor: Color = .primary

    var body: some View {
        HStack(spacing: 12) {
            SoftIconBadge(icon: icon, color: AppTheme.iconTone, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
            }
            Spacer()
        }
        .elevatedCard(padding: 14, cornerRadius: 14)
    }
}

private struct TimelineNodeRow: View {
    let session: TimelineSession
    let isFirst: Bool
    let isLast: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void

    private static let hmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            // Left Vertical Connected Rail
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : AppTheme.hairline)
                    .frame(width: 1.5, height: 16)

                ZStack {
                    Circle()
                        .fill(session.kind.swiftUIColor.opacity(0.16))
                        .frame(width: 16, height: 16)
                    Circle()
                        .fill(session.kind.swiftUIColor.opacity(0.85))
                        .frame(width: 7, height: 7)
                }

                Rectangle()
                    .fill(isLast ? Color.clear : AppTheme.hairline)
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 18)

            // Main Row Content (completely borderless!)
            VStack(alignment: .leading, spacing: 8) {
                Button(action: onToggleExpand) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .center, spacing: 10) {
                            // Fixed-width time range
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Self.hmFormatter.string(from: session.start)) – \(Self.hmFormatter.string(from: session.end))")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                Text(DurationFormatter.format(session.durationSeconds))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 102, alignment: .leading)

                            // State Pill
                            StatusPill(
                                text: session.displayTitle,
                                color: session.kind.swiftUIColor,
                                icon: session.isClamshell ? "moon" : session.kind.systemIcon
                            )

                            // Health vs Anomaly indicator
                            if session.isAnomalous {
                                StatusPill(text: "异常", color: AppTheme.critical)

                                if !session.sleepBlockers.isEmpty {
                                    Text(session.sleepBlockers.prefix(2).joined(separator: ", "))
                                        .font(.caption.monospaced().weight(.medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(AppTheme.critical.opacity(0.09))
                                        .foregroundStyle(AppTheme.critical)
                                        .clipShape(Capsule())
                                }

                                if session.darkWakeCount >= 5 {
                                    Text("暗唤醒 \(session.darkWakeCount) 次")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(AppTheme.warning.opacity(0.11))
                                        .foregroundStyle(AppTheme.warning)
                                        .clipShape(Capsule())
                                }
                            } else {
                                if session.kind == .sleep {
                                    StatusPill(text: "正常", color: AppTheme.positive, icon: "checkmark")
                                }
                                if let lidCue = lidCueText {
                                    Text(lidCue)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer(minLength: 8)

                            // Battery Delta & Drain Rate
                            if let sc = session.startCharge, let ec = session.endCharge {
                                let delta = ec - sc
                                let sign = delta > 0 ? "+" : ""
                                let deltaColor: Color = delta > 0 ? AppTheme.positive : (session.isAnomalous ? AppTheme.critical : .secondary)

                                HStack(spacing: 8) {
                                    Text("\(sc)% → \(ec)%")
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(session.isAnomalous ? .primary : .secondary)

                                    Text("\(sign)\(delta)%")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(deltaColor.opacity(session.isAnomalous ? 0.14 : 0.09))
                                        .foregroundStyle(deltaColor)
                                        .clipShape(Capsule())
                                        .frame(minWidth: 50)

                                    if let rate = session.drainRatePerHour {
                                        Text(String(format: "%.1f%%/h", rate))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(rate >= 1.5 && (session.kind == .sleep || session.kind == .sleepPrevented) ? AppTheme.critical : Color.secondary)
                                            .frame(width: 52, alignment: .trailing)
                                    }
                                }
                            }

                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.tertiary)
                        }

                        if session.isAnomalous, let summary = session.anomalySummary {
                            Text(summary)
                                .font(.caption)
                                .foregroundStyle(AppTheme.critical.opacity(0.9))
                                .padding(.leading, 112)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, session.isAnomalous ? 12 : 10)
                    .background(session.isAnomalous ? AppTheme.critical.opacity(0.048) : AppTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Expanded detail drawer
                if isExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 16) {
                            Text("完整时段：\(TimeFormatter.range(session.start, session.end))")
                            Text("电源：\(session.powerSource.displayName)")
                            if session.darkWakeCount > 0 {
                                Text("期间暗唤醒：\(session.darkWakeCount) 次")
                            }
                            if let rate = session.drainRatePerHour {
                                Text(String(format: "平均耗电：%.2f%%/小时", rate))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        if let startTrig = session.startTrigger ?? session.endTrigger {
                            let trigLine = [session.startTrigger, session.endTrigger].compactMap { $0 }.joined(separator: "  →  ")
                            Text("触发记录：\(trigLine.isEmpty ? startTrig : trigLine)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if let summary = session.anomalySummary {
                            Text("异常摘要：\(summary)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.critical)
                        }

                        if !session.sleepBlockers.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("关联防休眠 / 高嫌疑进程（按可能性排序）：")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)

                                ForEach(session.sleepBlockers.prefix(3), id: \.self) { proc in
                                    let explain = ProcessKnowledgeBase.explainProcess(proc)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("• \(proc)（\(explain.categoryTitle)）")
                                            .font(.caption.weight(.medium).monospaced())
                                            .foregroundStyle(AppTheme.critical)
                                        Text("  原因：\(explain.probableCause)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text("  建议：\(explain.recommendation)")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.brand)
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }

                        if !session.wakeReasons.isEmpty {
                            Text("唤醒原因：\(session.wakeReasons.prefix(4).map { "\($0)（\(ProcessKnowledgeBase.explainWakeReason($0))）" }.joined(separator: "；"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.bottom, 4)
                }
            }
            .padding(.bottom, isLast ? 0 : 8)
        }
    }

    private var lidCueText: String? {
        if session.startTrigger == "合盖进入休眠" && session.endTrigger == "开盖唤醒" {
            return "合盖 → 开盖"
        }
        if let endTrig = session.endTrigger, endTrig == "开盖唤醒" {
            return "开盖唤醒"
        }
        if let startTrig = session.startTrigger, startTrig == "开盖使用" {
            return "开盖使用"
        }
        return nil
    }
}
