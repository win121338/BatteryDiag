import SwiftUI
import BatteryDiagCore

struct AnomaliesView: View {
    let anomalies: [DiagnosticAnomaly]
    let onCopyCommand: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("异常诊断与排查建议")
                            .font(.title2.weight(.semibold))
                        Text("按严重程度排序，自动识别阻止休眠进程、异常掉电区间与高风险电源配置")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("共 \(anomalies.count) 项")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if anomalies.isEmpty {
                    VStack(spacing: 12) {
                        SoftIconBadge(icon: "checkmark.circle", color: AppTheme.positive, size: 46)
                        Text("未发现异常耗电或休眠阻断问题")
                            .font(.headline)
                        Text("系统休眠记录、电源阻止锁和电池硬件健康度均处于正常范围。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                    .elevatedCard()
                } else {
                    ForEach(anomalies) { item in
                        AnomalyCard(anomaly: item, onCopyCommand: onCopyCommand)
                    }
                }
            }
            .padding(22)
        }
    }
}

private struct AnomalyCard: View {
    let anomaly: DiagnosticAnomaly
    let onCopyCommand: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                StatusPill(text: anomaly.severity.displayName, color: anomaly.severity.swiftUIColor)

                Text(anomaly.category.rawValue)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(AppTheme.subtleFill)
                    .foregroundStyle(.secondary)
                    .clipShape(Capsule())

                ForEach(anomaly.suspectProcesses.prefix(3), id: \.self) { proc in
                    Text(proc)
                        .font(.caption.monospaced().weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(AppTheme.critical.opacity(0.09))
                        .foregroundStyle(AppTheme.critical)
                        .clipShape(Capsule())
                }

                Spacer()

                if let ts = anomaly.timestamp {
                    Text(TimeFormatter.compact(ts))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            Text(anomaly.title)
                .font(.system(size: 15, weight: .semibold))

            Text(anomaly.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.iconTone)
                        .padding(.top, 2)
                    Text("可能原因：\(anomaly.probableCause)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.brand)
                        .padding(.top, 2)
                    Text("处理建议：\(anomaly.recommendation)")
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.subtleFill)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if let cmd = extractCommand(from: anomaly.recommendation) {
                HStack(spacing: 10) {
                    Text(cmd)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Button {
                        onCopyCommand(cmd)
                    } label: {
                        Label("复制命令", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .elevatedCard(padding: 20)
    }

    private func extractCommand(from text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"`([^`]+)`"#) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: range)
        for m in matches {
            if m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) {
                let candidate = String(text[r])
                if candidate.contains(" ") {
                    return candidate
                }
            }
        }
        return nil
    }
}
