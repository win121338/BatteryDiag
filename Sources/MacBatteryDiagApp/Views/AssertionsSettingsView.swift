import SwiftUI
import BatteryDiagCore

struct AssertionsSettingsView: View {
    let assertions: AssertionsSnapshot
    let historicalBlockers: [HistoricalAssertionRecord]
    let topEnergyProcesses: [LiveProcessMetrics]
    let liveProcessMetrics: [Int: LiveProcessMetrics]
    let settings: PowerSettings
    let samplingPid: Int?
    let sampleResults: [Int: ProcessSampleAnalysis]
    let onDeepSample: (Int, String) -> Void
    let onCopyCommand: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("防休眠进程、动态能耗扫描与电源配置")
                        .font(.title2.weight(.semibold))
                    Text("自动扫描任意高耗电或阻止休眠的进程，无需终端命令，点击「深度诊断」即可快速分析进程卡死根源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 1. Live Process Assertions + One-click Deep Sampler
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("当前活跃防休眠锁")
                            .font(.headline)
                        Text("pmset -g assertions")
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }

                    let blocking = assertions.processAssertions.filter { $0.blocksSystemSleep }
                    if blocking.isEmpty {
                        HStack(spacing: 10) {
                            SoftIconBadge(icon: "checkmark.circle", color: AppTheme.positive, size: 30)
                            Text("当前没有进程正在阻止系统休眠。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(spacing: 10) {
                            ForEach(blocking) { item in
                                let meta = liveProcessMetrics[item.pid]
                                let explain = ProcessKnowledgeBase.explainProcess(
                                    item.processName,
                                    reason: item.reason,
                                    executablePath: meta?.executablePath
                                )

                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 8) {
                                        Text(item.processName)
                                            .font(.callout.weight(.semibold).monospaced())
                                        Text("PID \(item.pid)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.tertiary)
                                        StatusPill(text: item.assertionType, color: AppTheme.iconTone)

                                        if let m = meta {
                                            Text(String(format: "CPU %.1f%% · %.0f MB", m.cpuPercent, m.memoryMB))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(m.cpuPercent >= 30 ? AppTheme.critical : .secondary)
                                        }

                                        Spacer()

                                        Text("持续 \(DurationFormatter.format(item.durationSeconds))")
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(item.durationSeconds >= 1800 ? AppTheme.critical : .primary)

                                        deepSampleButton(pid: item.pid, name: item.processName)
                                    }

                                    if let m = meta {
                                        Text("\(m.sourceLabel)\(item.reason.isEmpty ? "" : " · 声明原因：\(item.reason)")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    } else if !item.reason.isEmpty {
                                        Text("声明原因：\(item.reason)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }

                                    Text("\(explain.categoryTitle)：\(explain.probableCause)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)

                                    if let analysis = sampleResults[item.pid] {
                                        SampleAnalysisDrawer(analysis: analysis, onCopyCommand: onCopyCommand)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AppTheme.subtleFill)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                }
                .elevatedCard(padding: 20)

                // 2. Dynamic Live High-Energy / Runaway Processes (catches ANY unknown process even without assertions!)
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("实时高耗能进程动态扫描")
                            .font(.headline)
                        Text("自动识别高 CPU / 高累计耗时 / 异常内存")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }

                    if topEnergyProcesses.isEmpty {
                        HStack(spacing: 10) {
                            SoftIconBadge(icon: "checkmark.circle", color: AppTheme.positive, size: 30)
                            Text("当前后台无明显高 CPU 或异常内存膨胀进程。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(spacing: 10) {
                            ForEach(topEnergyProcesses) { proc in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(proc.processName)
                                                    .font(.callout.weight(.semibold).monospaced())
                                                Text("PID \(proc.pid)")
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(.tertiary)
                                                Text(proc.sourceLabel)
                                                    .font(.caption2)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(AppTheme.iconTone.opacity(0.08))
                                                    .foregroundStyle(AppTheme.iconTone)
                                                    .clipShape(Capsule())
                                            }
                                            Text(proc.executablePath)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }

                                        Spacer()

                                        HStack(spacing: 12) {
                                            VStack(alignment: .trailing, spacing: 1) {
                                                Text(String(format: "CPU %.1f%%", proc.cpuPercent))
                                                    .font(.caption.weight(.semibold).monospacedDigit())
                                                    .foregroundStyle(proc.cpuPercent >= 35 ? AppTheme.critical : .primary)
                                                Text("累计 \(DurationFormatter.short(proc.cpuTimeSeconds))")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }

                                            Text(String(format: "%.0f MB", proc.memoryMB))
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(proc.memoryMB >= 300 ? AppTheme.warning : .secondary)
                                                .frame(width: 56, alignment: .trailing)

                                            deepSampleButton(pid: proc.pid, name: proc.processName)
                                        }
                                    }

                                    if let analysis = sampleResults[proc.pid] {
                                        SampleAnalysisDrawer(analysis: analysis, onCopyCommand: onCopyCommand)
                                    }
                                }
                                .padding(13)
                                .background(AppTheme.subtleFill)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                }
                .elevatedCard(padding: 20)

                // 3. Historical Long Blockers
                if !historicalBlockers.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("历史长时间阻止休眠记录")
                                .font(.headline)
                            Text("≥ 5 分钟")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(historicalBlockers.prefix(12).enumerated()), id: \.element.id) { idx, rec in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(rec.processName)
                                                .font(.callout.weight(.semibold).monospaced())
                                            Text(rec.assertionType)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.tertiary)
                                            if rec.stillActive {
                                                StatusPill(text: "进行中", color: AppTheme.critical)
                                            }
                                        }
                                        Text("\(TimeFormatter.compact(rec.startTime)) · \(rec.powerSource.displayName)\(rec.reason.isEmpty ? "" : " · \(rec.reason)")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(DurationFormatter.format(rec.durationSeconds))
                                            .font(.callout.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(rec.durationSeconds >= 1800 ? AppTheme.critical : .primary)
                                        if let drop = rec.chargeDrop, drop > 0 {
                                            Text("关联掉电 -\(drop)%")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(AppTheme.critical)
                                        }
                                    }
                                }
                                .padding(.vertical, 10)

                                if idx < min(historicalBlockers.count, 12) - 1 {
                                    Divider().opacity(0.55)
                                }
                            }
                        }
                    }
                    .elevatedCard(padding: 20)
                }

                // 4. Kernel Assertions
                if !assertions.kernelAssertions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("内核级硬件唤醒 / 阻止项")
                            .font(.headline)
                        VStack(spacing: 8) {
                            ForEach(assertions.kernelAssertions) { k in
                                HStack(spacing: 8) {
                                    StatusPill(text: k.type, color: AppTheme.iconTone)
                                    Text(k.owner)
                                        .font(.caption.monospaced().weight(.medium))
                                    Text(k.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(12)
                                .background(AppTheme.subtleFill)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                    .elevatedCard(padding: 20)
                }

                // 5. Power Settings (pmset -g custom)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("系统电源参数对比")
                            .font(.headline)
                        Text("pmset -g custom")
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }

                    let keys = ["sleep", "displaysleep", "hibernatemode", "standby", "powernap", "tcpkeepalive", "womp", "lidwake", "lowpowermode"]
                    let existingKeys = keys.filter { settings.battery[$0] != nil || settings.ac[$0] != nil }

                    if existingKeys.isEmpty {
                        Text("暂无可显示的 pmset 配置项。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 0) {
                            HStack {
                                Text("参数项").frame(width: 140, alignment: .leading)
                                Text("电池模式").frame(width: 80, alignment: .center)
                                Text("插电模式").frame(width: 80, alignment: .center)
                                Text("说明").frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(AppTheme.subtleFill)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                            ForEach(Array(existingKeys.enumerated()), id: \.element) { idx, key in
                                HStack {
                                    Text(key)
                                        .font(.caption.monospaced().weight(.medium))
                                        .frame(width: 140, alignment: .leading)
                                    Text(settings.battery[key] ?? "—")
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 80, alignment: .center)
                                    Text(settings.ac[key] ?? "—")
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 80, alignment: .center)
                                    Text(settingExplanation(key))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)

                                if idx < existingKeys.count - 1 {
                                    Divider().opacity(0.55)
                                }
                            }
                        }
                    }
                }
                .elevatedCard(padding: 20)
            }
            .padding(22)
        }
    }

    @ViewBuilder
    private func deepSampleButton(pid: Int, name: String) -> some View {
        let isThisSampling = samplingPid == pid
        Button {
            onDeepSample(pid, name)
        } label: {
            if isThisSampling {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("采样中...")
                }
            } else {
                Text(sampleResults[pid] != nil ? "重新诊断" : "深度诊断")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(samplingPid != nil)
        .help("对该进程执行 1 秒非侵入式调用栈采样，自动诊断是否存在卡死、渲染死循环或高 I/O")
    }

    private func settingExplanation(_ key: String) -> String {
        switch key {
        case "sleep": return "空闲休眠等待分钟数"
        case "displaysleep": return "熄屏等待分钟数"
        case "hibernatemode": return "休眠模式（3 为安全休眠，25 为深度磁盘休眠）"
        case "standby": return "长休眠后自动转深度待机"
        case "powernap": return "电能小憩（1 = 休眠期间后台同步）"
        case "tcpkeepalive": return "休眠期间维持 Wi-Fi/查找网络心跳"
        case "womp": return "局域网网络唤醒"
        case "lidwake": return "开盖自动唤醒"
        case "lowpowermode": return "低电量模式"
        default: return ""
        }
    }
}

private struct SampleAnalysisDrawer: View {
    let analysis: ProcessSampleAnalysis
    let onCopyCommand: (String) -> Void

    var body: some View {
        let tone: Color = {
            if analysis.kind == .unavailable { return AppTheme.iconTone }
            return analysis.isAbnormal ? AppTheme.critical : AppTheme.positive
        }()

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusPill(text: analysis.kind.rawValue, color: tone)
                if let mem = analysis.physicalFootprintMB {
                    Text(String(format: "物理内存 %.1f MB", mem))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if analysis.kind != .unavailable {
                    Text(analysis.mainThreadBusy ? "主线程忙等中" : "主线程空闲")
                        .font(.caption2)
                        .foregroundStyle(analysis.mainThreadBusy ? AppTheme.critical : .secondary)
                }
                Spacer()
                Text("采样于 \(TimeFormatter.compact(analysis.sampledAt))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Text(analysis.summary)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Text("建议：\(analysis.recommendation)")
                .font(.caption)
                .foregroundStyle(AppTheme.brand)
                .fixedSize(horizontal: false, vertical: true)

            if !analysis.hotFrames.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动识别的关键热点调用栈：")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    ForEach(analysis.hotFrames, id: \.self) { frame in
                        Text("↳ \(frame)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.cardBackground.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
