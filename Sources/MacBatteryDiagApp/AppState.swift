import Foundation
import SwiftUI
import AppKit
import BatteryDiagCore

enum SidebarTab: String, CaseIterable, Identifiable {
    case overview = "体检总览"
    case timeline = "休眠时间线"
    case anomalies = "异常诊断"
    case hardware = "电池硬件"
    case live = "进程与配置"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.medium"
        case .timeline: return "clock"
        case .anomalies: return "exclamationmark.circle"
        case .hardware: return "battery.100"
        case .live: return "slider.horizontal.3"
        }
    }
}

enum WindowRangeOption: Int, CaseIterable, Identifiable {
    case day1 = 24
    case day3 = 72
    case day7 = 168

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .day1: return "近 24 小时"
        case .day3: return "近 3 天"
        case .day7: return "近 7 天"
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedTab: SidebarTab = .overview
    @Published var windowRange: WindowRangeOption = .day1
    @Published var isLoading: Bool = false
    @Published var report: DiagnosticReport?
    @Published var toastMessage: String?
    @Published var samplingPid: Int?
    @Published var sampleResults: [Int: ProcessSampleAnalysis] = [:]

    private let engine = DiagnosticEngine()

    init() {
        refresh()
    }

    func refresh() {
        isLoading = true
        let hours = windowRange.rawValue
        let engine = self.engine

        Task.detached(priority: .userInitiated) {
            let result = engine.run(windowHours: hours)
            await MainActor.run {
                self.report = result
                self.isLoading = false
            }
        }
    }

    func runDeepSample(pid: Int, processName: String) {
        guard samplingPid == nil else { return }
        samplingPid = pid

        Task.detached(priority: .userInitiated) {
            let analysis = ProcessSampler.sampleAndAnalyze(pid: pid, processName: processName, durationSeconds: 1)
            await MainActor.run {
                self.sampleResults[pid] = analysis
                self.samplingPid = nil
            }
        }
    }

    func copyMarkdownReport() {
        guard let report else { return }
        let md = ReportExporter.toMarkdown(report)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showToast("已复制 Markdown 诊断报告到剪贴板")
    }

    func saveReportPanel(asJSON: Bool = false) {
        guard let report else { return }
        let panel = NSSavePanel()
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let stamp = f.string(from: Date())
        panel.nameFieldStringValue = asJSON ? "battery-diag-\(stamp).json" : "battery-diag-\(stamp).md"
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let content = asJSON ? try ReportExporter.toJSON(report) : ReportExporter.toMarkdown(report)
                try content.write(to: url, atomically: true, encoding: .utf8)
                showToast("报告已保存到 \(url.lastPathComponent)")
            } catch {
                showToast("保存失败：\(error.localizedDescription)")
            }
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }
}

extension AnomalySeverity {
    var swiftUIColor: Color {
        switch self {
        case .critical: return AppTheme.critical
        case .warning: return AppTheme.warning
        case .info: return AppTheme.brand
        }
    }
}

extension TimelineSessionKind {
    var swiftUIColor: Color {
        switch self {
        case .charging: return AppTheme.positive
        case .sleep: return AppTheme.sleepTone
        case .activeOnBattery: return AppTheme.activeTone
        case .darkWake: return AppTheme.warning
        case .sleepPrevented: return AppTheme.critical
        }
    }

    var systemIcon: String {
        switch self {
        case .charging: return "bolt"
        case .sleep: return "moon"
        case .activeOnBattery: return "laptopcomputer"
        case .darkWake: return "eye"
        case .sleepPrevented: return "exclamationmark.circle"
        }
    }
}
